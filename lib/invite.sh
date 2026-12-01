# shellcheck shell=bash
# bip-home: bip invite - a QR code that brings a new person into your circle, with their own
# profile (BipPlay) or account (BipPic). `bip pair` is different: it connects your own devices.
#
# APIs used (called from this computer, on the 127.0.0.1 ports):
#   BipPlay  POST /invites   Authorization: Bearer <BIPPLAY_TOKEN>  [X-BipPlay-Parent-Pin: <pin>]
#            {"server": "<https address the app uses>", "name", "kind": "adult"|"kid", "kids": {"age", "timeZone"}}
#            -> {"url": ".../join/bipplay/<code>", "invite": {"expiresAt", ...}, "profile", ["app_link"]}
#            Works once, for 7 days (bipplay_server/invites.py TTL_S).
#   BipPic   POST /family/invites   x-api-key: <Immich API key of the family admin>   {"name", "role": "adult"|"kid"}
#            -> {"url": ".../join/<code>", "approved", "expires_at", ["app_link", "qr_link"]}
#            Works once, for 2 days (bippic_server/family.py INVITE_HOURS).
#   Circle   (both apps: one QR code for photos and videos) the same BipPic call with the family
#            admin's key (bip-home's Immich key is the admin's) plus "videos": true [, "age": 3-17]
#            -> as above, plus {"videos": true|false, ["videos_problem"]}. BipPic asks BipPlay for the
#            video half over the private Docker network (POST /invites/internal, shared token
#            CIRCLE_INVITE_TOKEN, see compose.sh); nothing here talks to BipPlay. The QR code is
#            BipPic's invite page (qr_link): step 1 photos (2 days), step 2 videos (7 days).
#            "videos": false (BipPlay unreachable) = a photos-only invite; videos_problem says why.
#            An older BipPic answers without "videos": photos only too.
# App links (the QR code):
#   bipplay://invite?c=<code>&s=<server>[&fp=<sha256>][&k=kid&n=<name>&a=<age>]
#   bippic://join?s=<server>&c=<code>[&fp=<sha256>]
# When the server answers with its own app_link for the same address, that one is used.
# BipPic's QR code is its web invite page instead (qr_link: <public address>/join/<code>[#fp=..]) when given.

urlenc() { python3 -c 'import sys,urllib.parse;print(urllib.parse.quote(sys.argv[1],safe=""))' "$1"; }

# invite_link SERVER_APP_LINK OUR_LINK FP -> the link for the QR code.
# Uses the server's link when it points at the same address (it may carry more), else ours;
# then sets fp (Home Wi-Fi) or removes it (other modes: a real certificate must not be pinned).
invite_link() {
  python3 - "$1" "$2" "$3" <<'PY'
import sys, urllib.parse as u
srv, ours, fp = sys.argv[1], sys.argv[2], sys.argv[3]
def parts(link):
    p = u.urlsplit(link)
    return p, u.parse_qsl(p.query, keep_blank_values=True)
p, q = parts(ours)
if srv:
    sp, sq = parts(srv)
    want, got = dict(q), dict(sq)
    if sp.scheme == p.scheme and got.get("c") and got.get("s", "").rstrip("/") == want["s"].rstrip("/"):
        p, q = sp, sq
q = [(k, v) for k, v in q if k != "fp"] + ([("fp", fp)] if fp else [])
print(u.urlunsplit((p.scheme, p.netloc, p.path, u.urlencode(q, quote_via=u.quote, safe=""), "")))
PY
}

# "7 days (Mon 07 Dec 14:05)" from an epoch time
invite_expiry() {
  python3 -c 'import sys, time
e = int(float(sys.argv[1])); h = round(max(0, e - time.time()) / 3600)
left = (str(round(h / 24)) + " days") if h >= 36 else (str(h) + " hours")
print(left + " (" + time.strftime("%a %d %b %H:%M", time.localtime(e)) + ")")' "$1"
}

invite_usage() {
  cat <<EOF
Usage: bip invite [circle|bipplay|bippic] [--adult NAME | --kid NAME [--age N]] [--mode lan|tailscale|domain] [--pin PIN]

  Makes a one-time QR code for a new person: they scan it in the app (BipPlay: Join a circle > Scan QR code; BipPic: Join with an invite)
  and get their own profile (BipPlay) or account (BipPic).
  circle     both apps installed: one QR code for photos and videos (their BipPic account and
             their BipPlay profile). Needs BipPic's family features (Tailscale or a domain).
  --age N    kids: 3 to 17 (turns on "BipPlay picks" for that age)
  --mode     how their phone reaches the server (default: the best one you have; a circle invite
             always uses the addresses the two servers are set up with)
  --pin      BipPlay's parent PIN, if you set one (else it is asked; or BIP_PARENT_PIN=...)

  Your own phone or TV (full access, no new profile)? Use: bip pair
EOF
}

# Default: the installed app, or ask when both are. -> INV_APP
invite_pick_app() {
  if has_app bipplay && has_app bippic; then
    local a def=1
    if circle_ready; then
      def=3
      say "Invite to which app?   1) BipPlay (videos)   2) BipPic (family photos)   3) Both: photos and videos (one QR code)"
      ask a "Choose 1, 2 or 3" "$def"
    else
      say "Invite to which app?   1) BipPlay (videos)   2) BipPic (family photos)"
      ask a "Choose 1 or 2" "$def"
    fi
    case "$a" in 1|bipplay) INV_APP=bipplay ;; 2|bippic) INV_APP=bippic ;; 3|circle|both) INV_APP=circle ;; *) die "Please answer 1, 2 or 3." ;; esac
  elif has_app bipplay; then INV_APP=bipplay
  elif has_app bippic; then INV_APP=bippic
  else die "Neither BipPlay nor BipPic is installed."; fi
}

invite_detail() { printf '%s' "$HTTP_BODY" | json_get 'd.get("detail") or ""' 2>/dev/null || true; }

# Where the new person gets the app.
invite_get_app_text() { # app
  local repo="https://github.com/bip-apps/BipPlay/releases" friends=""
  [ "$1" = bippic ] && repo="https://github.com/bip-apps/BipPic/releases"
  # The "for friends" page of the BipPic server is public only with your own domain.
  if has_app bippic && has_access domain && [ -n "$(url_photos domain)" ]; then friends="$(url_photos domain)/family/get"; fi
  if [ -n "$friends" ]; then printf '%s or %s' "$friends" "$repo"; else printf '%s' "$repo"; fi
}

invite_reach_text() { # mode
  case "$1" in
    lan) printf 'The phone must be on your home Wi-Fi.' ;;
    tailscale) printf 'The phone needs the Tailscale app, signed in to your Tailscale network (tailscale.com/download).' ;;
    domain) printf 'Works anywhere, nothing else to install.' ;;
  esac
}

invite_create_bipplay() { # mode name kind age pin -> sets INV_CODE INV_EXPIRES INV_SERVER_LINK INV_SERVER
  local mode="$1" name="$2" kind="$3" age="$4" pin="$5" body detail
  INV_SERVER="$(url_play "$mode")"
  [ -n "$INV_SERVER" ] || die "No BipPlay address for '$mode' (see: bip access list)."
  body="$(python3 -c 'import json, sys
s, n, k, a, tz = sys.argv[1:6]
o = {"server": s, "name": n, "kind": k}
if k == "kid":
    kids = {"timeZone": tz} if tz else {}
    if a:
        kids["age"] = int(a)
    o["kids"] = kids
print(json.dumps(o))' "$INV_SERVER" "$name" "$kind" "$age" "$CONF_TZ")"
  local url="http://127.0.0.1:${CONF_PORT_BIPPLAY}/invites" try
  for try in 1 2; do
    if [ -n "$pin" ]; then http POST "$url" "$body" "$(bipplay_auth_header)" "X-BipPlay-Parent-Pin: $pin"
    else http POST "$url" "$body" "$(bipplay_auth_header)"; fi
    # A parent PIN is set and none was given: ask once, then try again.
    if [ "$try" = 1 ] && [ "$HTTP_CODE" = 403 ] && [ -z "$pin" ]; then
      case "$(invite_detail)" in
        *PIN*) ask_secret pin "BipPlay's parent PIN (hidden)"
          [ -n "$pin" ] || die "BipPlay asks for the parent PIN: bip invite ... --pin PIN"
          continue ;;
      esac
    fi
    break
  done
  detail="$(invite_detail)"
  case "$HTTP_CODE" in
    2*) ;;
    000) die "BipPlay doesn't answer (bip status, bip logs bipplay)." ;;
    401) die "BipPlay refused bip-home's key (bip doctor)." ;;
    403) case "$detail" in *PIN*) die "Wrong parent PIN." ;; *) die "BipPlay refused: ${detail:-HTTP 403}" ;; esac ;;
    404|405) die "This BipPlay server has no invites yet: bip update" ;;
    503) die "BipPlay can't make invites yet (${detail:-HTTP 503}). Try: bip update" ;;
    *) die "BipPlay refused the invite (HTTP $HTTP_CODE${detail:+: $detail})." ;;
  esac
  INV_CODE="$(printf '%s' "$HTTP_BODY" | json_get 'd.get("code") or d["url"].rstrip("/").rsplit("/", 1)[-1]')"
  INV_EXPIRES="$(printf '%s' "$HTTP_BODY" | json_get '(d.get("invite") or {}).get("expiresAt") or d.get("expires_at") or ""')"
  INV_SERVER_LINK="$(printf '%s' "$HTTP_BODY" | json_get 'd.get("app_link") or ""')"
}

invite_create_bippic() { # mode name kind [age videos] -> sets INV_CODE INV_EXPIRES INV_SERVER_LINK INV_QR_LINK INV_SERVER INV_APPROVED
  # With videos=1 (circle invite) also INV_VIDEOS (1 = the video half was made) and INV_VIDEOS_PROBLEM.
  local mode="$1" name="$2" kind="$3" age="${4:-}" videos="${5:-0}" key detail body
  INV_SERVER="$(url_photos "$mode")"
  [ -n "$INV_SERVER" ] || die "No BipPic address for '$mode' (see: bip access list)."
  key="$(secret_get IMMICH_API_KEY)"
  [ -n "$key" ] || die "bip-home has no Immich key for BipPic yet: bip apply"
  if [ "$videos" = 1 ]; then
    body="$(json_obj name "$name" role "$kind" videos @true ${age:+age "@$age"})"
  else
    body="$(json_obj name "$name" role "$kind")"
  fi
  http POST "http://127.0.0.1:${CONF_PORT_BIPPIC}/family/invites" "$body" "x-api-key: $key"
  detail="$(invite_detail)"
  case "$HTTP_CODE" in
    2*) ;;
    000) die "BipPic doesn't answer (bip status, bip logs bippic)." ;;
    401) die "BipPic didn't accept bip-home's Immich key (bip doctor; a new key: bip secret set IMMICH_API_KEY)." ;;
    403) [ "$videos" = 1 ] && die "BipPic refused: only the family admin can invite to videos too (${detail:-HTTP 403}). Make it in the BipPic app (admin > Photos and videos)."
         die "BipPic refused the invite (${detail:-HTTP 403})." ;;
    404|405) die "BipPic's family features are off. They need Tailscale or a domain: bip access add tailscale" ;;
    409) [ "$videos" = 1 ] && die "BipPic isn't linked to BipPlay yet: bip apply (or bip update), then try again."
         die "BipPic refused the invite (HTTP 409${detail:+: $detail})." ;;
    *) die "BipPic refused the invite (HTTP $HTTP_CODE${detail:+: $detail})." ;;
  esac
  INV_VIDEOS=0; INV_VIDEOS_PROBLEM=""
  if [ "$videos" = 1 ]; then
    case "$(printf '%s' "$HTTP_BODY" | json_get 'd.get("videos")' 2>/dev/null)" in True|true) INV_VIDEOS=1 ;; esac
    INV_VIDEOS_PROBLEM="$(printf '%s' "$HTTP_BODY" | json_get 'd.get("videos_problem") or ""' 2>/dev/null || true)"
    if [ "$INV_VIDEOS" != 1 ] && [ -z "$INV_VIDEOS_PROBLEM" ]; then
      INV_VIDEOS_PROBLEM="This BipPic server doesn't make circle invites yet: photos only (bip update)."
    fi
  fi
  INV_CODE="$(printf '%s' "$HTTP_BODY" | json_get 'd.get("code") or d["url"].rstrip("/").rsplit("/", 1)[-1]')"
  INV_EXPIRES="$(printf '%s' "$HTTP_BODY" | json_get 'd.get("expires_at") or ""')"
  INV_SERVER_LINK="$(printf '%s' "$HTTP_BODY" | json_get 'd.get("app_link") or ""')"
  INV_APPROVED="$(printf '%s' "$HTTP_BODY" | json_get 'd.get("approved")' 2>/dev/null || true)"
  INV_QR_LINK="$(printf '%s' "$HTTP_BODY" | json_get 'd.get("qr_link") or ""')"
}

cmd_invite() {
  local app="" name="" kind="" age="" mode="" pin="${BIP_PARENT_PIN:-}"
  INV_APP=""; INV_QR_LINK=""; INV_CODE=""; INV_EXPIRES=""; INV_SERVER_LINK=""; INV_SERVER=""; INV_APPROVED=""
  INV_VIDEOS=0; INV_VIDEOS_PROBLEM=""
  while [ $# -gt 0 ]; do
    case "$1" in
      bipplay|play|videos) app=bipplay ;;
      bippic|pic|photos) app=bippic ;;
      circle|both|all) app=circle ;;
      --kid|--adult|--age|--mode|--pin)
        [ $# -ge 2 ] || die "$1 needs a value (bip invite --help)."
        case "$1" in
          --kid) kind=kid; name="$2" ;;
          --adult) kind=adult; name="$2" ;;
          --age) age="$2" ;;
          --mode) mode="$2" ;;
          --pin) pin="$2" ;;
        esac
        shift ;;
      -h|--help|help) invite_usage; return 0 ;;
      *) invite_usage >&2; die "Unknown option: $1" ;;
    esac
    shift
  done

  [ -n "$app" ] || { invite_pick_app; app="$INV_APP"; }
  local vmode=""
  if [ "$app" = circle ]; then
    has_circle || die "A circle invite (photos and videos) needs both BipPlay and BipPic on this server."
    circle_ready || die "Circle invites need BipPic's family features (passkeys): Tailscale or your own domain. Add one: bip access add tailscale"
  else
    has_app "$app" || die "$app isn't installed here."
  fi

  # How the new phone reaches the server.
  case "$mode" in home|wifi) mode=lan ;; esac
  if [ "$app" = circle ]; then
    # The servers put their own addresses in a circle invite: BipPic's family address (photos)
    # and BIPPLAY_PUBLIC_URL (videos, the best BipPlay address). --mode can't change them.
    [ -z "$mode" ] || [ "$mode" = "$(passkey_mode)" ]       || die "A circle invite uses BipPic's family address ($(bippic_family_url)); --mode $mode is for one app: bip invite bipplay --mode $mode"
    mode="$(passkey_mode)"; vmode="$(best_play_mode)"
  elif [ -z "$mode" ]; then
    if [ "$app" = bipplay ]; then mode="$(best_play_mode)"; else mode="$(passkey_mode)"; fi
  fi
  if [ "$app" = bippic ] && [ -z "$(passkey_mode)" ]; then
    die "BipPic family invites need Tailscale or your own domain (passkeys). Add one: bip access add tailscale"
  fi
  [ -n "$mode" ] || die "No access is set up yet: bip access add tailscale (or lan)."
  case "$mode" in lan|tailscale|domain) ;; *) die "--mode is lan, tailscale or domain." ;; esac
  has_access "$mode" || die "'$mode' access is not on (see: bip access list)."

  # Who.
  if [ -z "$name" ]; then
    [ "${BIP_YES:-0}" = 1 ] && die "Say who: bip invite --adult NAME, or --kid NAME --age N"
    ask name "First name of the person you invite" ""
    local k; ask k "Is $name an adult or a kid? (adult/kid)" adult
    case "$k" in a|adult|A|Adult) kind=adult ;; k|kid|K|Kid|child) kind=kid ;; *) die "Please answer adult or kid." ;; esac
    if [ "$kind" = kid ] && [ "$app" != bippic ] && [ -z "$age" ]; then
      ask age "Age (3 to 17, Enter to skip)" ""
    fi
  fi
  name="$(printf '%s' "$name" | tr -d '\r\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
  [ -n "$name" ] && [ "${#name}" -le 40 ] || die "The name must be 1 to 40 characters."
  if [ -n "$age" ]; then
    [ "$kind" = kid ] || die "--age goes with --kid."
    case "$age" in *[!0-9]*) die "--age is a number from 3 to 17." ;; esac
    [ "$age" -ge 3 ] && [ "$age" -le 17 ] || die "--age is a number from 3 to 17."
    [ "$app" = bippic ] && { dim "  (BipPic doesn't use the age.)"; age=""; }
  fi

  local fp="" ours link app_name="BipPlay" reach
  [ "$mode" = lan ] && { fp="$(lan_cert_fp)"; [ -n "$fp" ] || die "The Home Wi-Fi certificate is missing: bip access add lan"; }
  if [ "$app" = bipplay ]; then
    invite_create_bipplay "$mode" "$name" "$kind" "$age" "$pin"
    ours="bipplay://invite?c=$(urlenc "$INV_CODE")&s=$(urlenc "$INV_SERVER")"
    [ "$kind" = kid ] && ours="$ours&k=kid&n=$(urlenc "$name")${age:+&a=$age}"
  elif [ "$app" = circle ]; then
    app_name="photos and videos"
    invite_create_bippic "$mode" "$name" "$kind" "$age" 1
    ours="bippic://join?s=$(urlenc "$INV_SERVER")&c=$(urlenc "$INV_CODE")"
  else
    app_name="BipPic"
    invite_create_bippic "$mode" "$name" "$kind"
    ours="bippic://join?s=$(urlenc "$INV_SERVER")&c=$(urlenc "$INV_CODE")"
  fi
  # A circle invite whose video half couldn't be made is a BipPic invite (photos only).
  if [ "$app" = circle ] && [ "$INV_VIDEOS" != 1 ]; then
    warn "${INV_VIDEOS_PROBLEM:-Photos only: BipPlay's half couldn't be made.}"
    app=bippic; app_name="BipPic"; vmode=""
  fi
  reach="$(invite_reach_text "$mode")"
  if [ -n "$vmode" ] && [ "$vmode" != "$mode" ]; then
    reach="Photos: $reach Videos: $(invite_reach_text "$vmode")"
  fi
  link="$(invite_link "$INV_SERVER_LINK" "$ours" "$fp")"
  # BipPic: the QR code is the server's web invite page (qr_link): a phone camera opens it (download
  # + "open in BipPic"), and the app scans the same code to join. Used only when it is on the chosen
  # address; its #fp= is set for Home Wi-Fi and removed otherwise. Fallback: the bippic:// link.
  local qr="$link"
  case "$INV_QR_LINK" in
    "$INV_SERVER"/*) qr="${INV_QR_LINK%%#*}"; [ -n "$fp" ] && qr="$qr#fp=$fp" ;;
  esac

  emit invite_app "$app"; emit invite_name "$name"; emit invite_kind "$kind"; emit invite_qr "$qr"
  emit invite_link "$link"; emit invite_code "$INV_CODE"; emit invite_server "$INV_SERVER"
  [ -n "$INV_EXPIRES" ] && emit invite_valid "$(invite_expiry "$INV_EXPIRES")"
  emit invite_reach "$reach"
  [ "$app" = circle ] && emit invite_videos 1
  [ -n "$INV_VIDEOS_PROBLEM" ] && emit invite_problem "$INV_VIDEOS_PROBLEM"
  step "Invite $name ($kind) to $app_name"
  show_qr "$qr"
  command -v qrencode >/dev/null 2>&1 || warn "No QR code: install qrencode (sudo apt install qrencode), or send the link below."
  say "  Link:    $qr"
  [ "$qr" != "$link" ] && say "  App:     $link"
  say "  Code:    $INV_CODE"
  if [ -n "$INV_EXPIRES" ]; then say "  Valid:   works once, expires in $(invite_expiry "$INV_EXPIRES")"
  else say "  Valid:   works once."; fi
  [ "$app" = circle ] && say "           (that is the photos part; the videos part lasts 7 days)"
  say "  Address: $INV_SERVER"
  [ "$app" = circle ] && say "  Videos:  $(url_play "$vmode")"
  say ""
  say "  ${C_B}On the new phone${C_0}"
  if [ "$app" = circle ]; then
    say "   1. Scan the code above with the phone's camera: the page offers BipPic (photos) and BipPlay (videos)."
    say "   2. In BipPic tap ${C_B}Join with an invite${C_0} (or \"Open in BipPic\" on the page), and scan it again."
    say "      They create their account and their passkey (fingerprint or face, no password)."
    say "   3. Then BipPic offers \"Also join videos in BipPlay\" (or step 2 on the page): install BipPlay, it opens ${name}'s profile."
    say "   4. $reach"
    [ "$kind" = kid ] && say "   Kids rules (channels, daily time, bedtime): in BipPlay on your phone, in ${name}'s profile."
    say ""
    dim "  Your own phone or TV instead (full access, no new profile)? Use: bip pair"
    return 0
  fi
  if [ "$qr" != "$link" ]; then
    say "   1. Scan the code above with the phone's camera: the page offers BipPic (also at $(invite_get_app_text "$app"))."
    say "   2. In BipPic tap ${C_B}Join with an invite${C_0} (or \"Open in BipPic\" on the page), and scan it again."
  else
    say "   1. Install $app_name: $(invite_get_app_text "$app")"
    if [ "$app" = bippic ]; then say "   2. Open it, tap ${C_B}Join with an invite${C_0}, and scan the code above."
    else say "   2. Open it: ${C_B}Settings${C_0} > ${C_B}Home server${C_0} > ${C_B}Join a circle${C_0} > ${C_B}Scan QR code${C_0}, and scan the code above."; fi
  fi
  say "   3. $reach"
  if [ "$app" = bipplay ]; then
    say "   BipPlay works right away; it joins your server the first time it reaches it, and opens ${name}'s profile."
    [ "$kind" = kid ] && say "   Kids rules (channels, daily time, bedtime): in BipPlay on your phone, in ${name}'s profile."
  else
    say "   4. They create their account and their passkey (fingerprint or face, no password)."
    if [ "$INV_APPROVED" = True ] || [ "$INV_APPROVED" = true ]; then
      say "   If BipPic says \"waiting for approval\", approve the request in BipPic > ${C_B}Family${C_0} on your phone."
    else
      say "   Then approve the request in BipPic > ${C_B}Family${C_0} on your phone."
    fi
  fi
  [ "$mode" = lan ] && say "   Home Wi-Fi: the link carries the server's certificate fingerprint (needs BipPlay 0.21.1+ or BipPic 0.7.0+)."
  say ""
  dim "  Your own phone or TV instead (full access, no new profile)? Use: bip pair"
}
