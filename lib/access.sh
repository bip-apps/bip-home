# shellcheck shell=bash
# bip-home: the three ways to reach the server.
#   lan        Home Wi-Fi only: HTTPS on the home network with a certificate made here (apps pin it)
#   tailscale  private network for your own devices, at home and away (recommended)
#   domain     your own domain through a Cloudflare Tunnel (needed by nobody, nice for sharing photos)

# ----------------------------------------------------------------------------------------------
# Home Wi-Fi: self-signed certificate. The apps can't verify it with a public authority, so the
# pairing link carries its SHA-256 fingerprint (&fp=...) and the apps pin it (needs app support).
# ----------------------------------------------------------------------------------------------
lan_prepare() {
  local ip host crt="$BIP_HOME/certs/lan.crt" key="$BIP_HOME/certs/lan.key" cur_ip=""
  ip="${CONF_LAN_IP:-$(lan_ip_detect)}"
  [ -n "$ip" ] || die "Couldn't find this computer's address on the home network."
  CONF_LAN_IP="$ip"
  host="$(hostname -s 2>/dev/null || echo bip-home)"
  mkdir -p "$BIP_HOME/certs"; chmod 755 "$BIP_HOME/certs"
  if [ -f "$crt" ]; then
    cur_ip="$(openssl x509 -in "$crt" -noout -ext subjectAltName 2>/dev/null | grep -o 'IP Address:[0-9.]*' | head -n1 | cut -d: -f2)"
  fi
  if [ ! -f "$crt" ] || [ "$cur_ip" != "$ip" ]; then
    [ -f "$crt" ] && warn "The home address changed ($cur_ip -> $ip): new certificate; phones must scan a new QR code."
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 3650 \
      -subj "/CN=bip-home ${host}" \
      -addext "subjectAltName=IP:${ip},DNS:${host}.local,DNS:${host}" \
      -addext "keyUsage=digitalSignature" -addext "extendedKeyUsage=serverAuth" \
      -keyout "$key.tmp" -out "$crt.tmp" >/dev/null 2>&1 || die "openssl couldn't make the certificate."
    chmod 600 "$key.tmp"; chmod 644 "$crt.tmp"
    mv "$key.tmp" "$key"; mv "$crt.tmp" "$crt"
    ok "Home Wi-Fi certificate made for $ip (valid 10 years)."
  fi
}

# ----------------------------------------------------------------------------------------------
# Tailscale
# ----------------------------------------------------------------------------------------------
ts_allowed() { [ "${CONF_NO_TAILSCALE:-0}" != 1 ]; }

ts_name() { # MagicDNS name of this machine, e.g. myserver.tail1234.ts.net
  tailscale status --json 2>/dev/null | python3 -c 'import json,sys
try: print((json.load(sys.stdin).get("Self") or {}).get("DNSName","").rstrip("."))
except Exception: print("")'
}
ts_state() {
  tailscale status --json 2>/dev/null | python3 -c 'import json,sys
try: print(json.load(sys.stdin).get("BackendState",""))
except Exception: print("")'
}

tailscale_prepare() {
  if ! ts_allowed; then
    [ -n "$CONF_TS_NAME" ] || die "Tailscale is disabled here (BIP_NO_TAILSCALE=1) and no BIP_TS_NAME was given."
    warn "Not touching Tailscale (test mode). Using the name ${CONF_TS_NAME}."
    return 0
  fi
  if ! command -v tailscale >/dev/null 2>&1; then
    step "Installing Tailscale"
    curl -fsSL https://tailscale.com/install.sh | sh || die "Tailscale didn't install. See https://tailscale.com/download/linux"
  fi
  if [ "$(ts_state)" != Running ]; then
    step "Connecting this server to your Tailscale account"
    say "  Tailscale prints a link: open it (on your phone or computer) and sign in."
    say "  No account yet? It's free: sign up with Google, Microsoft or Apple on that page."
    tailscale up || die "tailscale up failed. Run it again: sudo tailscale up"
  fi
  CONF_TS_NAME="$(ts_name)"
  [ -n "$CONF_TS_NAME" ] || die "Tailscale is connected but has no name. In the Tailscale admin page, turn on MagicDNS (DNS tab)."
  ok "Tailscale name: $CONF_TS_NAME"
}

# Make `tailscale serve` match the apps and access chosen (HTTPS, valid certificates, tailnet only).
tailscale_sync() {
  ts_allowed || { warn "Test mode: tailscale serve left untouched."; return 0; }
  command -v tailscale >/dev/null 2>&1 || return 0
  local want=()   # "port target"
  if has_access tailscale; then
    has_app bipplay && want+=("${CONF_TS_PORT_PLAY} http://127.0.0.1:${CONF_PORT_BIPPLAY}")
    if has_app bippic; then
      want+=("${CONF_TS_PORT_PHOTOS} http://127.0.0.1:${CONF_PORT_PROXY}")
      want+=("${CONF_TS_PORT_AUTH} http://127.0.0.1:${CONF_PORT_POCKETID}")
    fi
  fi
  local p t w
  for p in "$CONF_TS_PORT_PLAY" "$CONF_TS_PORT_PHOTOS" "$CONF_TS_PORT_AUTH"; do
    t=""; for w in "${want[@]}"; do [ "${w%% *}" = "$p" ] && t="${w#* }"; done
    if [ -n "$t" ]; then
      if ! tailscale serve --bg --https="$p" "$t" >/dev/null 2>"$RUN_DIR/ts.err"; then
        cat "$RUN_DIR/ts.err" >&2
        die "tailscale serve failed. In the Tailscale admin page (DNS tab) turn on MagicDNS and HTTPS Certificates, then run: bip apply"
      fi
      ok "Tailscale: https://${CONF_TS_NAME}:${p} -> ${t}"
    elif [ -f "$BIP_HOME/.ts-port-$p" ]; then
      tailscale serve --https="$p" off >/dev/null 2>&1 || true
    fi
    if [ -n "$t" ]; then : >"$BIP_HOME/.ts-port-$p"; else rm -f "$BIP_HOME/.ts-port-$p"; fi
  done
}

tailscale_unserve_all() {
  ts_allowed || return 0
  command -v tailscale >/dev/null 2>&1 || return 0
  local p
  for p in "$CONF_TS_PORT_PLAY" "$CONF_TS_PORT_PHOTOS" "$CONF_TS_PORT_AUTH"; do
    [ -f "$BIP_HOME/.ts-port-$p" ] && { tailscale serve --https="$p" off >/dev/null 2>&1 || true; rm -f "$BIP_HOME/.ts-port-$p"; }
  done
  return 0
}

# ----------------------------------------------------------------------------------------------
# Own domain through a Cloudflare Tunnel
# ----------------------------------------------------------------------------------------------
# domain_prepare photos.example.org  -> names for photos / sign-in / BipPlay, and the tunnel token
domain_prepare() {
  local photos="${1:-$CONF_DOMAIN_PHOTOS}" parent token api
  if [ -z "$photos" ]; then
    if has_app bippic; then ask photos "Your photo address (for example photos.smithfamily.net)" ""
    else ask photos "Your BipPlay address (for example play.smithfamily.net)" ""; fi
  fi
  photos="${photos#https://}"; photos="${photos%%/*}"
  case "$photos" in *.*.*) ;; *) die "Use a full name with your domain, like photos.smithfamily.net" ;; esac
  parent="${photos#*.}"
  if has_app bippic; then
    CONF_DOMAIN_PHOTOS="$photos"
    CONF_DOMAIN_AUTH="${BIP_DOMAIN_AUTH:-${CONF_DOMAIN_AUTH:-auth.$parent}}"
    has_app bipplay && CONF_DOMAIN_PLAY="${BIP_DOMAIN_PLAY:-${CONF_DOMAIN_PLAY:-play.$parent}}"
  else
    CONF_DOMAIN_PLAY="$photos"
  fi

  if [ -z "$(secret_get CF_TUNNEL_TOKEN)" ]; then
    token="${BIP_CF_TUNNEL_TOKEN:-}"
    if [ -z "$token" ]; then
      cat <<EOF

  ${C_B}Cloudflare Tunnel${C_0} (free; nothing is opened on your router)
   1. Your domain must already use Cloudflare (dash.cloudflare.com > Add a domain).
   2. Open ${C_B}https://one.dash.cloudflare.com${C_0} > Networks > Tunnels > ${C_B}Create a tunnel${C_0}
      (type Cloudflared), name it "home".
   3. On the "Install connector" page pick ${C_B}Docker${C_0}: the command shown ends with
      --token eyJ... : copy only that long eyJ... text.
EOF
      ask_secret token "  Paste the tunnel token (hidden)"
    fi
    token="$(printf '%s' "$token" | sed 's/.*--token[ =]//; s/[[:space:]]//g')"
    case "$token" in eyJ*) ;; *) die "That doesn't look like a tunnel token (it starts with eyJ)." ;; esac
    secret_set CF_TUNNEL_TOKEN "$token"
  fi

  api="${BIP_CF_API_TOKEN:-}"
  if [ -z "$api" ] && [ "${BIP_YES:-0}" != 1 ]; then
    say ""
    say "  Optional: a Cloudflare API token lets bip-home add the addresses for you."
    say "  (dash.cloudflare.com > My Profile > API Tokens > Create: permissions"
    say "   Account / Cloudflare Tunnel / Edit and Zone / DNS / Edit.) Press Enter to skip."
    ask_secret api "  API token (hidden, optional)"
  fi
  if [ -n "$api" ]; then
    cloudflare_configure "$api" || warn "Automatic Cloudflare setup didn't work: add the addresses by hand (below)."
  fi
}

# Public hostnames the user (or the API) must add to the tunnel.
domain_routes() { # prints "hostname service [path]"
  if has_app bippic; then
    echo "$CONF_DOMAIN_PHOTOS http://$(cname caddy):8780"
    echo "$CONF_DOMAIN_AUTH http://$(cname pocket-id):1411"
  fi
  has_app bipplay && [ -n "$CONF_DOMAIN_PLAY" ] && echo "$CONF_DOMAIN_PLAY http://$(cname bipplay):8787"
  # Friends' encrypted copies (docs/buddy.md): one path per friend, to that friend's store only.
  declare -F buddy_routes >/dev/null && buddy_routes
  return 0
}

domain_print_routes() {
  say "  In Cloudflare: Zero Trust > Networks > Tunnels > your tunnel > ${C_B}Public Hostnames${C_0} > Add:"
  printf '    %-34s %-34s %s\n' "Hostname" "Service (type HTTP)" "Path"
  local h s p; while read -r h s p; do printf '    %-34s %-34s %s\n' "$h" "$s" "$p"; emit cf_route "$h $s${p:+ $p}"; done < <(domain_routes)
}

# Configure the tunnel's public hostnames and DNS with the Cloudflare API (documented endpoints:
# PUT /accounts/{account}/cfd_tunnel/{tunnel}/configurations and POST /zones/{zone}/dns_records).
cloudflare_configure() {
  local api="$1" tok acct tunnel ingress zone h s parent auth="Authorization: Bearer $1"
  tok="$(secret_get CF_TUNNEL_TOKEN)"
  # The tunnel token is base64 JSON {"a": account tag, "t": tunnel id, "s": secret} (cloudflared's TunnelToken).
  acct="$(printf '%s' "$tok" | base64 -d 2>/dev/null | python3 -c 'import json,sys;print(json.load(sys.stdin)["a"])' 2>/dev/null)" || return 1
  tunnel="$(printf '%s' "$tok" | base64 -d 2>/dev/null | python3 -c 'import json,sys;print(json.load(sys.stdin)["t"])' 2>/dev/null)" || return 1
  [ -n "$acct" ] && [ -n "$tunnel" ] || return 1
  ingress="$(domain_routes | python3 -c 'import json,sys
rules=[]
for l in sys.stdin:
    f=l.split()
    if len(f) < 2: continue
    r={"hostname":f[0],"service":f[1]}
    if len(f) > 2: r["path"]=f[2]
    rules.append(r)
rules.append({"service":"http_status:404"})
print(json.dumps({"config":{"ingress":rules}}))')"
  http PUT "https://api.cloudflare.com/client/v4/accounts/$acct/cfd_tunnel/$tunnel/configurations" "$ingress" "$auth"
  case "$HTTP_CODE" in 2*) ok "Cloudflare tunnel routes set." ;; *) warn "Cloudflare said $HTTP_CODE for the tunnel routes."; return 1 ;; esac
  while read -r h s; do
    parent="$h"; zone=""
    while [ -z "$zone" ] && [ "${parent#*.}" != "$parent" ]; do
      parent="${parent#*.}"
      http GET "https://api.cloudflare.com/client/v4/zones?name=$parent" "" "$auth"
      zone="$(printf '%s' "$HTTP_BODY" | json_get '(d.get("result") or [{}])[0].get("id","")' 2>/dev/null || true)"
    done
    [ -n "$zone" ] || { warn "No Cloudflare zone found for $h"; return 1; }
    http POST "https://api.cloudflare.com/client/v4/zones/$zone/dns_records" \
      "$(json_obj type CNAME name "$h" content "$tunnel.cfargotunnel.com" proxied @true)" "$auth"
    case "$HTTP_CODE" in
      2*) ok "DNS: $h" ;;
      400) ok "DNS: $h (already there)" ;;
      *) warn "Cloudflare said $HTTP_CODE for the DNS record of $h"; return 1 ;;
    esac
  done < <(domain_routes)
  touch "$BIP_HOME/.cf-auto"
}

# ----------------------------------------------------------------------------------------------
# bip access add|remove|list
# ----------------------------------------------------------------------------------------------
access_prepare() { # mode [arg]
  case "$1" in
    lan) lan_prepare ;;
    tailscale) tailscale_prepare ;;
    domain) domain_prepare "${2:-}" ;;
    *) die "Unknown access '$1'. Use: lan (Home Wi-Fi), tailscale, or domain <name>" ;;
  esac
}

access_list() {
  local m any=0
  step "How your devices reach this server"
  for m in lan tailscale domain; do
    has_access "$m" || continue
    any=1
    case "$m" in
      lan) say "  ${C_B}Home Wi-Fi${C_0} (self-signed certificate, fingerprint below; apps must support pinning)" ;;
      tailscale) say "  ${C_B}Tailscale${C_0} (your devices, at home and away)" ;;
      domain) say "  ${C_B}Own domain${C_0} (Cloudflare Tunnel)" ;;
    esac
    has_app bipplay && [ -n "$(url_play "$m")" ] && say "    BipPlay: $(url_play "$m")"
    has_app bippic && [ -n "$(url_photos "$m")" ] && say "    BipPic:  $(url_photos "$m")"
    has_app bippic && [ -n "$(url_auth "$m")" ] && [ "$m" = "$(passkey_mode)" ] && say "    Sign-in (passkeys): $(url_auth "$m")"
    [ "$m" = lan ] && say "    Certificate SHA-256: $(lan_cert_fp)"
  done
  [ "$any" = 1 ] || say "  None yet. Add one: bip access add tailscale"
}

cmd_access() {
  local sub="${1:-list}"; shift || true
  case "$sub" in
    list|ls) access_list ;;
    add)
      local m="${1:-}"; [ -n "$m" ] || die "Usage: bip access add lan|tailscale|domain <photos.example.org>"
      [ "$m" = home ] || [ "$m" = wifi ] && m=lan
      local before; before="$(passkey_mode)"
      access_prepare "$m" "${2:-}"
      CONF_ACCESS="$(list_add "$CONF_ACCESS" "$m")"
      conf_save
      apply_all
      if has_app bippic && [ -n "$before" ] && [ "$before" != "$(passkey_mode)" ]; then
        warn "BipPic's sign-in address moved to $(url_auth "$(passkey_mode)"): everyone must add their passkey again."
        bippic_passkey_link || true
      fi
      [ "$m" = domain ] && [ ! -f "$BIP_HOME/.cf-auto" ] && domain_print_routes
      access_list
      ;;
    remove|rm|del)
      local m="${1:-}"; [ -n "$m" ] || die "Usage: bip access remove lan|tailscale|domain"
      [ "$m" = home ] || [ "$m" = wifi ] && m=lan
      has_access "$m" || die "'$m' is not on."
      CONF_ACCESS="$(list_del "$CONF_ACCESS" "$m")"
      [ "$m" = domain ] && secret_set CF_TUNNEL_TOKEN ""
      conf_save
      apply_all
      access_list
      ;;
    *) die "Usage: bip access list | add <lan|tailscale|domain> [name] | remove <mode>" ;;
  esac
}
