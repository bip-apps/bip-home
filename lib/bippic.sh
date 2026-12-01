# shellcheck shell=bash disable=SC2120,SC2119
# bip-home: BipPic = Immich (photo library) + Pocket ID (passkeys) + the BipPic server (family).
#
# APIs used (checked against the sources of Immich v3.4.2 and Pocket ID v2.19.3):
#   Immich   GET  /api/server/ping                    -> {"res":"pong"}
#            GET  /api/server/config                  -> isInitialized
#            POST /api/auth/admin-sign-up             {email,name,password}   (only before the first user)
#            POST /api/auth/login                     {email,password} -> accessToken
#            GET  /api/api-keys, POST /api/api-keys   {name,permissions[]} -> secret
#            PUT  /api/api-keys/{id}                  {name,permissions[]}  (adds permissions to an older key)
#            GET/PUT /api/system-config               (oauth.*, server.externalDomain)
#   PocketID GET  /healthz
#            GET  /api/signup/setup                   204 while no admin exists
#            POST /api/signup/setup                   {username,email,firstName,lastName}
#            STATIC_API_KEY env + X-API-Key header    (admin "static API user", made by Pocket ID)
#            GET/POST/PUT /api/oidc/clients[/{id}]    POST /api/oidc/clients/{id}/secrets {secret}
#            CLI: /app/pocket-id one-time-access-token <email>  -> sign-in link /lc/<token>

IMMICH_PERMS='["adminUser.create","adminUser.read","adminUser.update","adminUser.delete","user.read","person.read","face.read","asset.read"]'
OIDC_CLIENT_ID="immich"

immich_url() { printf 'http://127.0.0.1:%s' "$CONF_PORT_IMMICH"; }
pocket_url() { printf 'http://127.0.0.1:%s' "$CONF_PORT_POCKETID"; }
pocket_key_header() { printf 'X-API-Key: %s' "$(secret_get POCKETID_STATIC_API_KEY)"; }

# ---------------------------------------------------------------------------------------------
# Immich, installed the official way (its own docker-compose.yml and example.env), in $BIP_HOME/immich
# ---------------------------------------------------------------------------------------------
immich_check_conflict() {
  local proj
  docker inspect immich_server >/dev/null 2>&1 || return 0
  proj="$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' immich_server 2>/dev/null)"
  [ "$proj" = "$BIP_HOME/immich" ] && return 0
  die "An Immich is already running on this computer (folder: ${proj:-unknown}).
  bip-home can't adopt an existing Immich yet. Install only BipPlay (BIP_APPS=bipplay),
  or follow BipPic's server/SETUP.md to add BipPic to your Immich by hand."
}

immich_install() {
  local d="$BIP_HOME/immich" rel="$CONF_IMMICH_RELEASE" base
  immich_check_conflict
  mkdir -p "$d" "$CONF_PHOTOS_DIR" "$CONF_DATA_DIR/immich-db"
  base="https://github.com/immich-app/immich/releases/download/$rel"
  if [ ! -f "$d/docker-compose.yml" ] || [ "${1:-}" = refresh ]; then
    step "Getting Immich $rel (official files)"
    curl -fsSL "$base/docker-compose.yml" -o "$d/docker-compose.yml.new" || die "Couldn't download Immich's docker-compose.yml"
    curl -fsSL "$base/example.env" -o "$d/example.env" || die "Couldn't download Immich's example.env"
    # Only change: listen on this machine only (the original is open to the whole network).
    grep -q "^      - '2283:2283'" "$d/docker-compose.yml.new" \
      || die "Immich's docker-compose.yml changed shape; bip-home needs an update (port line not found)."
    sed -i "s|^      - '2283:2283'|      - '127.0.0.1:\${IMMICH_PORT:-2283}:2283'|" "$d/docker-compose.yml.new"
    mv "$d/docker-compose.yml.new" "$d/docker-compose.yml"
  fi
  # Our settings on top of example.env (DB password made here: letters and digits only, as Immich asks).
  local dbpw; dbpw="$(secret IMMICH_DB_PASSWORD gen_alnum 32)"
  {
    sed -e '/^UPLOAD_LOCATION=/d' -e '/^DB_DATA_LOCATION=/d' -e '/^DB_PASSWORD=/d' -e '/^# *TZ=/d' -e '/^TZ=/d' "$d/example.env"
    echo ""
    echo "# --- set by bip-home ---"
    echo "UPLOAD_LOCATION=$CONF_PHOTOS_DIR"
    echo "DB_DATA_LOCATION=$CONF_DATA_DIR/immich-db"
    echo "DB_PASSWORD=$dbpw"
    echo "TZ=$CONF_TZ"
    echo "IMMICH_PORT=$CONF_PORT_IMMICH"
  } | write_env "$d/.env"
  # Join bip-home's network so Caddy, BipPic and Pocket ID reach it as http://immich_server:2283.
  cat >"$d/docker-compose.override.yml" <<EOF
# Added by bip-home: Immich also joins bip-home's network.
services:
  immich-server:
    networks: [default, bip]
networks:
  bip:
    external: true
    name: ${CONF_NETWORK}
EOF
  step "Starting Immich (first start downloads about 2 GB)"
  dc_immich up -d || die "Immich didn't start: cd $d && docker compose logs"
  say "  Waiting for Immich..."
  wait_http "$(immich_url)/api/server/ping" 900 || die "Immich didn't answer. Look at: cd $d && docker compose logs immich-server"
  ok "Immich is running."
}

immich_login() { # -> IMMICH_TOKEN
  local pw; pw="$(secret_get IMMICH_ADMIN_PASSWORD)"
  http POST "$(immich_url)/api/auth/login" "$(json_obj email "$CONF_EMAIL" password "$pw")"
  case "$HTTP_CODE" in 2*) ;; *) return 1 ;; esac
  IMMICH_TOKEN="$(printf '%s' "$HTTP_BODY" | json_get 'd["accessToken"]')"
}

immich_admin_setup() {
  local init name
  http GET "$(immich_url)/api/server/config" ""
  init="$(printf '%s' "$HTTP_BODY" | json_get 'd.get("isInitialized")' 2>/dev/null || echo "")"
  if [ "$init" = "false" ] || [ "$init" = "False" ]; then
    name="${CONF_EMAIL%%@*}"
    http POST "$(immich_url)/api/auth/admin-sign-up" \
      "$(json_obj email "$CONF_EMAIL" name "$name" password "$(secret IMMICH_ADMIN_PASSWORD gen_alnum 20)")"
    case "$HTTP_CODE" in 2*) ok "Immich admin account created for $CONF_EMAIL." ;;
      *) die "Immich refused to create the admin account (HTTP $HTTP_CODE)." ;; esac
  fi
  immich_login || die "Couldn't sign in to Immich as $CONF_EMAIL (was the admin made by someone else?).
  Create an API key by hand (see BipPic server/SETUP.md step 7) and save it with:
  bip secret set IMMICH_API_KEY"
  if [ -z "$(secret_get IMMICH_API_KEY)" ]; then
    http POST "$(immich_url)/api/api-keys" "{\"name\":\"BipPic (bip-home)\",\"permissions\":$IMMICH_PERMS}" \
      "Authorization: Bearer $IMMICH_TOKEN"
    case "$HTTP_CODE" in 2*) ;; *) die "Immich refused to create the API key for BipPic (HTTP $HTTP_CODE)." ;; esac
    secret_set IMMICH_API_KEY "$(printf '%s' "$HTTP_BODY" | json_get 'd["secret"]')"
    ok "Immich API key for BipPic created (8 permissions)."
  else
    immich_key_permissions
  fi
}

# Keys made by older bip-home versions lack newer permissions (adminUser.update: a person who joins a
# Home-Wi-Fi-only server chooses their password). Add the missing ones to bip-home's own key, by name.
immich_key_permissions() {
  local id body
  http GET "$(immich_url)/api/api-keys" "" "Authorization: Bearer $IMMICH_TOKEN"
  case "$HTTP_CODE" in 2*) ;; *) return 0 ;; esac
  id="$(printf '%s' "$HTTP_BODY" | WANT="$IMMICH_PERMS" python3 -c 'import json,os,sys
want=json.loads(os.environ["WANT"])
for k in json.load(sys.stdin):
    if k.get("name")=="BipPic (bip-home)" and "all" not in (k.get("permissions") or []) and set(want)-set(k.get("permissions") or []):
        print(k["id"]); break' 2>/dev/null || true)"
  [ -n "$id" ] || return 0
  body="{\"name\":\"BipPic (bip-home)\",\"permissions\":$IMMICH_PERMS}"
  http PUT "$(immich_url)/api/api-keys/$id" "$body" "Authorization: Bearer $IMMICH_TOKEN"
  case "$HTTP_CODE" in
    2*) ok "Immich API key for BipPic: permissions updated." ;;
    *) warn "Couldn't add permissions to BipPic's Immich key (HTTP $HTTP_CODE). In Immich: Account Settings > API Keys > 'BipPic (bip-home)', add adminUser.update." ;;
  esac
}

# Immich OAuth -> Pocket ID (or off when there is no passkey address), and Immich's public address.
immich_configure_oauth() {
  local mode issuer photos secret cfg
  mode="$(passkey_mode)"
  immich_login || { warn "Couldn't sign in to Immich to set up passkey sign-in."; return 1; }
  http GET "$(immich_url)/api/system-config" "" "Authorization: Bearer $IMMICH_TOKEN"
  case "$HTTP_CODE" in 2*) ;; *) warn "Couldn't read Immich's settings (HTTP $HTTP_CODE)."; return 1 ;; esac
  issuer="$(url_auth "$mode")"; photos="$(url_photos "${mode:-lan}")"; secret="$(secret_get POCKETID_OIDC_SECRET)"
  cfg="$(printf '%s' "$HTTP_BODY" | ISSUER="$issuer" PHOTOS="$photos" SECRET="$secret" CID="$OIDC_CLIENT_ID" python3 -c '
import json, os, sys
c = json.load(sys.stdin)
o = c["oauth"]
if os.environ["ISSUER"]:
    o.update(enabled=True, issuerUrl=os.environ["ISSUER"], clientId=os.environ["CID"],
             clientSecret=os.environ["SECRET"], scope="openid email profile",
             buttonText="Sign in with passkey", autoRegister=False, mobileOverrideEnabled=False)
else:
    o["enabled"] = False
c["passwordLogin"]["enabled"] = True
c["server"]["externalDomain"] = os.environ["PHOTOS"]
print(json.dumps(c))')"
  http PUT "$(immich_url)/api/system-config" "$cfg" "Authorization: Bearer $IMMICH_TOKEN"
  case "$HTTP_CODE" in
    2*) if [ -n "$issuer" ]; then ok "Immich: 'Sign in with passkey' uses $issuer"; else ok "Immich: password sign-in (home-only)."; fi ;;
    *) warn "Immich refused the sign-in settings (HTTP $HTTP_CODE)."; return 1 ;;
  esac
}

# ---------------------------------------------------------------------------------------------
# Pocket ID: admin account (passkey added in the browser), OIDC client for Immich
# ---------------------------------------------------------------------------------------------
pocketid_wait() {
  wait_http "$(pocket_url)/healthz" 180 || die "Pocket ID didn't start. Look at: bip logs pocket-id"
}

pocketid_setup() {
  pocketid_wait
  # 1. The admin account (same email as Immich's admin, so "Sign in with passkey" finds it).
  http GET "$(pocket_url)/api/signup/setup" ""
  if [ "$HTTP_CODE" = 204 ]; then
    http POST "$(pocket_url)/api/signup/setup" \
      "$(json_obj username admin email "$CONF_EMAIL" firstName "${CONF_EMAIL%%@*}" lastName "")"
    case "$HTTP_CODE" in 2*) ok "Pocket ID admin account created for $CONF_EMAIL." ;;
      *) die "Pocket ID refused to create the admin (HTTP $HTTP_CODE)." ;; esac
    rm -f "$BIP_HOME/.passkey-done"
  fi
  # 2. The OIDC client Immich (and the BipPic app) sign in through.
  local callbacks m u body
  callbacks="$(for m in domain tailscale; do
      has_access "$m" || continue; u="$(url_photos "$m")"; [ -n "$u" ] || continue
      printf '%s/auth/login\n%s/user-settings\n' "$u" "$u"; done
    printf 'app.immich:///oauth-callback\nbippic://oauth-callback\n')"
  http GET "$(pocket_url)/api/oidc/clients/$OIDC_CLIENT_ID" "" "$(pocket_key_header)"
  if [ "$HTTP_CODE" = 404 ]; then
    body="$(CB="$callbacks" CID="$OIDC_CLIENT_ID" python3 -c 'import json,os
print(json.dumps({"id":os.environ["CID"],"name":"Immich","callbackURLs":[l for l in os.environ["CB"].splitlines() if l],
  "isPublic":False,"pkceEnabled":True,"credentials":{}}))')"
    http POST "$(pocket_url)/api/oidc/clients" "$body" "$(pocket_key_header)"
    case "$HTTP_CODE" in 2*) ;; *) die "Pocket ID refused to create the Immich sign-in client (HTTP $HTTP_CODE)." ;; esac
    secret_set POCKETID_OIDC_SECRET ""
  elif [ "${HTTP_CODE:0:1}" = 2 ]; then
    body="$(printf '%s' "$HTTP_BODY" | CB="$callbacks" python3 -c 'import json,os,sys
c=json.load(sys.stdin); c["callbackURLs"]=[l for l in os.environ["CB"].splitlines() if l]; c["pkceEnabled"]=True
c.setdefault("credentials",{}); print(json.dumps(c))')"
    http PUT "$(pocket_url)/api/oidc/clients/$OIDC_CLIENT_ID" "$body" "$(pocket_key_header)"
    case "$HTTP_CODE" in 2*) ;; *) warn "Pocket ID refused to update the callback addresses (HTTP $HTTP_CODE)." ;; esac
  else
    die "Pocket ID's API didn't accept bip-home's key (HTTP $HTTP_CODE)."
  fi
  if [ -z "$(secret_get POCKETID_OIDC_SECRET)" ]; then
    local s; s="$(gen_hex 32)"
    http POST "$(pocket_url)/api/oidc/clients/$OIDC_CLIENT_ID/secrets" "$(json_obj secret "$s")" "$(pocket_key_header)"
    case "$HTTP_CODE" in 2*) secret_set POCKETID_OIDC_SECRET "$s" ;;
      *) die "Pocket ID refused the client secret (HTTP $HTTP_CODE)." ;; esac
    # Pocket ID may also have made its own secret when the client was created: remove the unused ones.
    local sid
    http GET "$(pocket_url)/api/oidc/clients/$OIDC_CLIENT_ID/secrets" "" "$(pocket_key_header)"
    for sid in $(printf '%s' "$HTTP_BODY" | MINE="$s" python3 -c 'import json,os,sys
d=json.load(sys.stdin); items=d if isinstance(d,list) else d.get("data",[])
print(" ".join(x["id"] for x in items if x.get("prefix") and not os.environ["MINE"].startswith(x["prefix"])))' 2>/dev/null); do
      http DELETE "$(pocket_url)/api/oidc/clients/$OIDC_CLIENT_ID/secrets/$sid" "" "$(pocket_key_header)"
    done
  fi
  ok "Pocket ID: sign-in client for Immich and BipPic ready."
}

# A one-time link (1 hour) that signs the admin in to Pocket ID, to add a passkey.
bippic_passkey_link() {
  need_pocketid || return 0
  container_running "$(cname pocket-id)" || return 1
  local out
  out="$(docker exec "$(cname pocket-id)" /app/pocket-id one-time-access-token "$CONF_EMAIL" 2>/dev/null | grep -o 'https://[^ ]*/lc/[^ ]*' | head -n1)"
  [ -n "$out" ] || { warn "Couldn't make a sign-in link. Try: bip passkey"; return 1; }
  emit passkey_link "$out"
  cat <<EOF

  ${C_B}Add your passkey (one time, about 1 minute)${C_0}
   1. On your phone or computer (connected to $( [ "$(passkey_mode)" = tailscale ] && echo "Tailscale" || echo "the internet" )), open:
        $out
      (works once, for 1 hour; a new one: ${C_B}bip passkey${C_0})
   2. Pocket ID signs you in: click ${C_B}Add Passkey${C_0} and confirm with your fingerprint, face or PIN.
   3. That's it: in Immich and BipPic choose "Sign in with passkey".
EOF
}

# The family app that invite links hand out (BipPic's /join page serves data/app/BipPic.apk).
bippic_fetch_apk() {
  local dir="$CONF_DATA_DIR/bippic/app" api tag url sums
  [ -f "$dir/BipPic.apk" ] && [ "${1:-}" != refresh ] && return 0
  api="$(curl -fsSL https://api.github.com/repos/bip-apps/BipPic/releases/latest 2>/dev/null)" || { warn "Couldn't reach GitHub for the BipPic app (invite pages will lack it)."; return 0; }
  tag="$(printf '%s' "$api" | json_get 'd["tag_name"]' 2>/dev/null)" || return 0
  url="$(printf '%s' "$api" | json_get '[a["browser_download_url"] for a in d["assets"] if a["name"].endswith(".apk") and "-TV-" not in a["name"]][0]' 2>/dev/null)" || return 0
  sums="$(printf '%s' "$api" | json_get '[a["browser_download_url"] for a in d["assets"] if a["name"]=="SHA256SUMS.txt"][0]' 2>/dev/null)" || sums=""
  mkdir -p "$dir"
  curl -fsSL "$url" -o "$dir/BipPic.apk.tmp" || { warn "BipPic app download failed."; return 0; }
  if [ -n "$sums" ]; then
    local want got
    want="$(curl -fsSL "$sums" | grep " ${url##*/}\$\|\*${url##*/}\$" | awk '{print $1}' | head -n1)"
    got="$(sha256sum "$dir/BipPic.apk.tmp" | awk '{print $1}')"
    if [ -z "$want" ] || [ "$want" != "$got" ]; then rm -f "$dir/BipPic.apk.tmp"; warn "BipPic app checksum mismatch: not used."; return 0; fi
  fi
  mv "$dir/BipPic.apk.tmp" "$dir/BipPic.apk"
  chown -R "$BIP_UID:$BIP_UID" "$dir" 2>/dev/null || true
  ok "BipPic app $tag ready for family invites."
}

bippic_wait() {
  wait_http "http://127.0.0.1:${CONF_PORT_BIPPIC}/health" 180 && { ok "BipPic server is running."; return 0; }
  bad "The BipPic server didn't answer. Look at: bip logs bippic"; return 1
}

# Everything BipPic needs, in order; safe to run again (each step checks what's already done).
bippic_apply() {
  immich_install
  immich_admin_setup
  if need_pocketid; then
    dc up -d pocket-id || die "Pocket ID didn't start."
    pocketid_setup
  fi
  immich_configure_oauth || true
  render_env_bippic
  bippic_fetch_apk
}

cmd_passkey() { has_app bippic || die "BipPic isn't installed."; need_pocketid || die "Passkeys need Tailscale or a domain: bip access add tailscale"; bippic_passkey_link; }
