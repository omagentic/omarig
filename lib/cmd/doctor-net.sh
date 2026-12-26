# shellcheck shell=bash
# omarig doctor: the private-network firewall checks.

# Doctor's private-network checks (A4, docs/security.md#attack-patterns) on the
# listed table ($1): the reject rules for both families, the exception sets
# against PRIVATE_NET_ALLOW, and one real connection attempt. The listing comes
# from the VM: only fixed text is matched and only address tokens are printed.
# Arguments:
#   $1: the omarig nftables table, as nft lists it
# Outputs:
#   Check results and text to stdout.
doctor::private_nets() {
  # long-line: printf's format string is one argument
  if printf '%s\n' "$1" \
    | grep -qE '^[[:space:]]*ip daddr \{.*comment "private networks \(A4\)"' \
    && printf '%s\n' "$1" \
    | grep -qE '^[[:space:]]*ip6 daddr \{.*comment "private networks \(A4\)"'; then
    doctor::ok "firewall blocks private networks (LAN, VPN, link-local)"
  else
    doctor::bad "firewall rule for private networks missing" \
      "($(omarig_cmd) setup)"
  fi
  doctor::fw_exceptions "$1"
  doctor::metadata_probe "$1"
}

# Doctor's exception lines: the loaded sets, then the same entries compared
# with PRIVATE_NET_ALLOW as the VM merges it.
# Globals:
#   PRIVATE_NET_ALLOW, VM_LINES (read)
# Arguments:
#   $1: the omarig nftables table, as nft lists it
# Outputs:
#   Check results and text to stdout.
doctor::fw_exceptions() {
  local sets want n4 n6 shown more v
  n4=$(doctor::fw_set_elements "$1" allow4) \
  n6=$(doctor::fw_set_elements "$1" allow6)
  sets=$(printf '%s\n%s\n' "${n4}" "${n6}" | grep -v '^$' || true)
  if [[ -z "${sets}" ]]; then
    doctor::ok "firewall exceptions: none"
  else
    shown=$(printf '%s\n' "${sets}" | head -n 8 | tr '\n' ' ')
    more=$(($(printf '%s\n' "${sets}" | wc -l) - 8))
    [[ "${more}" -le 0 ]] || shown="${shown}(+${more} more)"
    doctor::ok "firewall exceptions: ${shown% }"
  fi
  # The VM merges the entries the way setup does, so both sides compare in the
  # same form.
  if ! vm_lines 'omarig-vm firewall-allow -' <<<"${PRIVATE_NET_ALLOW}"; then
    doctor::bad \
      "firewall exceptions: the VM could not check PRIVATE_NET_ALLOW" \
      "($(omarig_cmd) setup)"
  else
    # Cut per family, like the loaded sets, so a long list doesn't differ only
    # by the cut.
    want=$(for v in 4 6; do printf '%s\n' "${VM_LINES}" \
      | sed -n "s/^allow${v} //p" | tr -s ', ' '\n' | doctor::addr_tokens; done)
    [[ "$(printf '%s\n' "${want}" \
      | doctor::ip_canon)" = "$(printf '%s\n' "${sets}" \
        | doctor::ip_canon)" ]] \
      || doctor::bad \
        "firewall exceptions differ from PRIVATE_NET_ALLOW in" \
        "${CONFIG_FILE} (${PRIVATE_NET_ALLOW:-none}) ($(omarig_cmd) setup)"
  fi
}

# Doctor's connection attempt to 169.254.169.254 (link-local, cloud metadata),
# skipped when a loaded IPv4 exception covers that address.
# Arguments:
#   $1: the omarig nftables table, as nft lists it
# Outputs:
#   Check results and text to stdout.
doctor::metadata_probe() {
  local rc e cover=""
  for e in $(doctor::fw_set_elements "$1" allow4); do
    doctor::ipv4_covers "${e}" 169.254.169.254 && {
      cover=${e}
      break
    }
  done
  if [[ -n "${cover}" ]]; then
    doctor::hint \
      "connection test to 169.254.169.254 skipped: the exception ${cover}" \
      "covers it"
    return
  fi
  rc=0
  vm_ssh "timeout 3 bash -c '</dev/tcp/169.254.169.254/80' 2>/dev/null" \
    </dev/null || rc=$?
  case ${rc} in
    0) doctor::bad \
      "VM reaches the link-local network (169.254.169.254:80, cloud" \
      "metadata)" ;;
    1) doctor::ok \
      "connection to 169.254.169.254 (link-local, cloud metadata) refused" ;;
    124) doctor::hint \
      "connection test to 169.254.169.254 timed out, which proves nothing" \
      "(the rules are checked above)" ;;
    *) doctor::hint \
      "connection test to 169.254.169.254 could not run (exit ${rc})" ;;
  esac
}

# Prints the addresses and networks in set $2 of the listed table $1, one per
# line (doctor::addr_tokens drops keywords and anything else from the VM).
# Arguments:
#   $1: the listed table
#   $2: the set's name
# Outputs:
#   Its result to stdout.
doctor::fw_set_elements() {
  # long-line: printf's format string is one argument
  printf '%s\n' "$1" | awk -v s="$2" '
    $1 == "set" && $2 == s && $3 == "{" {f = 1; next}
    f && $1 == "}" {exit}
    f {n = split($0, t, /[[:space:],{}=]+/); for (i = 1; i <= n; i++) if (t[i] != "") print t[i]}' \
    | doctor::addr_tokens
}

# Keeps the lines on stdin shaped like an address or network, at most 64: a
# dotted quad, or hex groups with at least two colons, each with an optional
# /prefix. Output from the VM is untrusted.
doctor::addr_tokens() {
  # long-line: one quoted grep program
  grep -E '^(([0-9]{1,3}\.){3}[0-9]{1,3}(/[0-9]{1,2})?|[0-9A-Fa-f]{0,4}(:[0-9A-Fa-f]{0,4}){2,7}(/[0-9]{1,3})?)$' \
    | head -n 64 || true
}

# Prints the addresses and networks on stdin in one form, sorted: always with a
# prefix, IPv6 with all eight groups. nft and Python may write the same network
# differently (/32, "::"). Anything invalid comes out marked with "?", so it
# never equals a valid entry.
# Outputs:
#   Its result to stdout.
doctor::ip_canon() {
  local t a l g out
  while IFS= read -r t; do
    [[ -n "${t}" ]] || continue
    if ! valid_ip_or_cidr "${t}"; then
      echo "?${t}"
      continue
    fi
    a=${t%/*} l=""
    case ${t} in */*) l=${t#*/} ;; esac
    case ${a} in
      *:*)
        out=""
        for g in $(ipv6_expand "${a}" | tr ':' ' '); do
          out="${out:+${out}:}$(printf '%x' "$((16#${g}))")"
        done
        echo "${out}/${l:-128}"
        ;;
      *) echo "${a}/${l:-32}" ;;
    esac
  done | LC_ALL=C sort
}

# Succeeds if IPv4 network or address $1 (from the VM, so checked first)
# contains address $2.
# Arguments:
#   $1: the network or address
#   $2: the address
# Returns:
#   0 if IPv4 network or address $1 (from the VM, so checked first) contains
#     address $2, 1 otherwise.
doctor::ipv4_covers() {
  local l=32
  case $1 in *:*) return 1 ;; esac
  valid_ip_or_cidr "$1" || return 1
  case $1 in */*) l=${1#*/} ;; esac
  # long-line: shfmt keeps a [[ ]] test on one line
  [[ $(($(ipv4_int "${1%/*}") & $(ipv4_mask "${l}"))) = $(($(ipv4_int "$2") & $(ipv4_mask "${l}"))) ]]
}
