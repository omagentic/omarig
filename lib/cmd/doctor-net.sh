# shellcheck shell=bash
# omarig doctor: the private-network firewall checks.

# Doctor's private-network checks (A4, docs/security.md#attack-patterns) on the listed table
# ($1): the reject rules for both families, the exception sets against PRIVATE_NET_ALLOW, and
# one real connection attempt. The listing comes from the VM: only fixed text is matched and
# only address tokens are printed.
doctor_private_nets() {
  local sets want n4 n6 shown more rc e v cover=""
  if printf '%s\n' "$1" | grep -qE '^[[:space:]]*ip daddr \{.*comment "private networks \(A4\)"' \
     && printf '%s\n' "$1" | grep -qE '^[[:space:]]*ip6 daddr \{.*comment "private networks \(A4\)"'; then
    ok "firewall blocks private networks (LAN, VPN, link-local)"
  else bad "firewall rule for private networks missing (omarig setup)"; fi
  n4=$(fw_set_elements "$1" allow4) n6=$(fw_set_elements "$1" allow6)
  sets=$(printf '%s\n%s\n' "$n4" "$n6" | grep -v '^$' || true)
  if [ -z "$sets" ]; then ok "firewall exceptions: none"
  else
    shown=$(printf '%s\n' "$sets" | head -n 8 | tr '\n' ' ')
    more=$(( $(printf '%s\n' "$sets" | wc -l) - 8 ))
    [ "$more" -le 0 ] || shown="$shown(+$more more)"
    ok "firewall exceptions: ${shown% }"
  fi
  # The VM merges the entries the way setup does, so both sides compare in the same form.
  if ! vm_lines 'omarig-vm firewall-allow -' <<<"$PRIVATE_NET_ALLOW"; then
    bad "firewall exceptions: the VM could not check PRIVATE_NET_ALLOW (omarig setup)"
  else
    # Cut per family, like the loaded sets, so a long list doesn't differ only by the cut.
    want=$(for v in 4 6; do printf '%s\n' "$VM_LINES" | sed -n "s/^allow$v //p" | tr -s ', ' '\n' | addr_tokens; done)
    [ "$(printf '%s\n' "$want" | ip_canon)" = "$(printf '%s\n' "$sets" | ip_canon)" ] \
      || bad "firewall exceptions differ from PRIVATE_NET_ALLOW in config.env (${PRIVATE_NET_ALLOW:-none}) (omarig setup)"
  fi
  for e in $n4; do ipv4_covers "$e" 169.254.169.254 && { cover=$e; break; }; done
  if [ -n "$cover" ]; then
    hint "connection test to 169.254.169.254 skipped: the exception $cover covers it"; return
  fi
  rc=0
  vm_ssh "timeout 3 bash -c '</dev/tcp/169.254.169.254/80' 2>/dev/null" </dev/null || rc=$?
  case $rc in
    0) bad "VM reaches the link-local network (169.254.169.254:80, cloud metadata)" ;;
    1) ok "connection to 169.254.169.254 (link-local, cloud metadata) refused" ;;
    124) hint "connection test to 169.254.169.254 timed out, which proves nothing (the rules are checked above)" ;;
    *) hint "connection test to 169.254.169.254 could not run (exit $rc)" ;;
  esac
}

# Prints the addresses and networks in set $2 of the listed table $1, one per line (addr_tokens
# drops keywords and anything else from the VM).
fw_set_elements() {
  printf '%s\n' "$1" | awk -v s="$2" '
    $1 == "set" && $2 == s && $3 == "{" {f = 1; next}
    f && $1 == "}" {exit}
    f {n = split($0, t, /[[:space:],{}=]+/); for (i = 1; i <= n; i++) if (t[i] != "") print t[i]}' \
    | addr_tokens
}

# Keeps the lines on stdin shaped like an address or network, at most 64: a dotted quad, or hex
# groups with at least two colons, each with an optional /prefix. Output from the VM is untrusted.
addr_tokens() {
  grep -E '^(([0-9]{1,3}\.){3}[0-9]{1,3}(/[0-9]{1,2})?|[0-9A-Fa-f]{0,4}(:[0-9A-Fa-f]{0,4}){2,7}(/[0-9]{1,3})?)$' \
    | head -n 64 || true
}

# Prints the addresses and networks on stdin in one form, sorted: always with a prefix, IPv6 with
# all eight groups. nft and Python may write the same network differently (/32, "::").
# Anything invalid comes out marked with "?", so it never equals a valid entry.
ip_canon() {
  local t a l g out
  while IFS= read -r t; do
    [ -n "$t" ] || continue
    if ! valid_ip_or_cidr "$t"; then echo "?$t"; continue; fi
    a=${t%/*} l=""
    case $t in */*) l=${t#*/} ;; esac
    case $a in
      *:*) out=""
        for g in $(ipv6_expand "$a" | tr ':' ' '); do out="${out:+$out:}$(printf '%x' "$((16#$g))")"; done
        echo "$out/${l:-128}" ;;
      *) echo "$a/${l:-32}" ;;
    esac
  done | LC_ALL=C sort
}

# Succeeds if IPv4 network or address $1 (from the VM, so checked first) contains address $2.
ipv4_covers() {
  local l=32
  case $1 in *:*) return 1 ;; esac
  valid_ip_or_cidr "$1" || return 1
  case $1 in */*) l=${1#*/} ;; esac
  [ $(( $(ipv4_int "${1%/*}") & $(ipv4_mask "$l") )) = $(( $(ipv4_int "$2") & $(ipv4_mask "$l") )) ]
}
