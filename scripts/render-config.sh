#!/bin/sh
set -eu
export LC_ALL=C

usage() {
    printf '%s\n' 'Usage:' \
        '  render-config.sh loopback' \
        '  render-config.sh lan ROUTER_IPV4 LAN_CIDR AVAHI_HOST.local' \
        '  render-config.sh print-stack < PACKAGE_VERSIONS' \
        '  render-config.sh bonjour UUID ROUTER_NAME PRINTER_IPV4 QUEUE DISPLAY_NAME URF PRINTER_TYPE MODEL PRODUCT' \
        '  render-config.sh scanner-pixma PRINTER_IPV4' \
        '  render-config.sh scanner-bonjour UUID DISPLAY_NAME MODEL' >&2
    exit 2
}

repo=$(CDPATH= cd -P "$(dirname "$0")/.." && pwd)

xml_replacement() {
    printf '%s' "$1" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g; s/[\\&|]/\\&/g'
}

valid_uuid() {
    case "$1" in ''|*[!0-9A-Fa-f-]*) return 1 ;; esac
    printf '%s\n' "$1" | grep -Eq '^[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}$'
}

valid_printer_ip() {
    case "$1" in ''|*[!0-9.]*) return 1 ;; esac
    awk -v ip="$1" 'BEGIN {
        if (split(ip, octets, /[.]/) != 4 || ip == "0.0.0.0") exit 1
        for (i=1; i<=4; i++) {
            if (octets[i] !~ /^(0|[1-9][0-9]?[0-9]?)$/ || octets[i] > 255) exit 1
        }
    }'
}

case "${1-}" in
    print-stack)
        [ "$#" -eq 1 ] || usage
        awk -F '\t' '
            {
                version=$2
                sub(/^[0-9]+:/, "", version)
                if (!match(version, /^[0-9]+\.[0-9]+\.[0-9]+/)) exit 1
                upstream[$1]=substr(version, RSTART, RLENGTH)
            }
            END {
                if (!upstream["cups-daemon"] || !upstream["cups-filters"] ||
                    !upstream["printer-driver-gutenprint"] || !upstream["ghostscript"]) exit 1
                printf "CUPS %s + cups-filters %s + Gutenprint %s + Ghostscript %s\n",
                    upstream["cups-daemon"], upstream["cups-filters"],
                    upstream["printer-driver-gutenprint"], upstream["ghostscript"]
            }
        '
        ;;
    loopback)
        [ "$#" -eq 1 ] || usage
        sed '/@LAN_LISTEN@/d; /@LAN_ALLOW@/d; /@AVAHI_HOST@/d' "$repo/config/cupsd.conf.in"
        ;;
    lan)
        [ "$#" -eq 4 ] || usage
        lan_ip=$2
        lan_cidr=$3
        avahi_host=${4%.}
        case "$lan_ip/$lan_cidr" in *[!0-9./]*) usage ;; esac
        case "$avahi_host" in .local|.*|*[!A-Za-z0-9.-]*) usage ;; *.local) ;; *) usage ;; esac
        awk -v ip="$lan_ip" -v cidr="$lan_cidr" '
            function ipv4(text, octet, num, i) {
                if (split(text, octet, /\./) != 4) return -1
                for (i=1; i<=4; i++) {
                    if (octet[i] !~ /^(0|[1-9][0-9]?[0-9]?)$/ || octet[i] > 255) return -1
                    num = num * 256 + octet[i]
                }
                return num
            }
            BEGIN {
                if (split(cidr, network, "/") != 2 || network[2] !~ /^[1-9][0-9]?$/ || network[2] > 32) exit 1
                first=ipv4(network[1]); router=ipv4(ip); size=2^(32-network[2])
                exit (router <= 0 || first < 0 || first % size || router < first || router >= first + size)
            }
        ' || usage
        sed -e "s|@LAN_LISTEN@|Listen $lan_ip:631|" \
            -e "s|@LAN_ALLOW@|Allow from $lan_cidr|" \
            -e "s|@AVAHI_HOST@|$avahi_host|" "$repo/config/cupsd.conf.in"
        ;;
    bonjour)
        [ "$#" -eq 10 ] || usage
        uuid=${2#urn:uuid:}
        router_name=$3
        printer_ip=$4
        queue=$5
        name=$6
        urf=$7
        printer_type=$8
        model=${9:-Canon MG6100 series}
        product=${10}
        valid_uuid "$uuid" || usage
        case "$router_name" in ''|*[!A-Za-z0-9.-]*) usage ;; esac
        case "$queue" in ''|[-.]*|*[!A-Za-z0-9_.-]*) usage ;; esac
        case "$name" in ''|*[[:cntrl:]]*) usage ;; esac
        [ "${#queue}" -le 127 ] && [ "${#name}" -le 63 ] || usage
        [ "${#urf}" -le 251 ] || usage
        printf '%s\n' "$urf" | grep -Eq '^[A-Z][0-9A-Z.-]*(,[A-Z][0-9A-Z.-]*)*$' || usage
        printf '%s\n' "$printer_type" | grep -Eq '^(0|[1-9][0-9]{0,9})$' || usage
        [ "$printer_type" -le 4294967295 ] || usage
        printer_type_hex=$(printf '0x%X' "$printer_type")
        case "$model" in *[[:cntrl:]]*) usage ;; esac
        [ "${#model}" -le 252 ] || usage
        case "$product" in
            *[[:cntrl:]]*) usage ;;
            \(?*\)) ;;
            *) product="($model)" ;;
        esac
        [ "${#product}" -le 247 ] || product='(Canon MG6100 series)'
        valid_printer_ip "$printer_ip" || usage
        name_replacement=$(xml_replacement "$name")
        model_replacement=$(xml_replacement "$model")
        product_replacement=$(xml_replacement "$product")
        sed -e "s|@PRINTER_UUID@|$uuid|" -e "s|@PRINTER_LOCATION@|via $router_name|" \
            -e "s|@PRINTER_WEB@|http://$printer_ip/|" -e "s|@CUPS_QUEUE@|$queue|" \
            -e "s|@PRINTER_URF@|$urf|" -e "s|@PRINTER_TYPE@|$printer_type_hex|" \
            -e "/<name>/s|@DISPLAY_NAME@|$name_replacement|" \
            -e "/<txt-record>ty=/s|@PRINTER_MODEL@|$model_replacement|" \
            -e "/<txt-record>product=/s|@PRINTER_PRODUCT@|$product_replacement|" \
            "$repo/config/mg6150-airprint.service.in"
        ;;
    scanner-pixma)
        [ "$#" -eq 2 ] && valid_printer_ip "$2" || usage
        printf 'auto_detection=no\nbjnp://%s:8612\n' "$2"
        ;;
    scanner-bonjour)
        [ "$#" -eq 4 ] || usage
        uuid=${2#urn:uuid:}
        if [ "$uuid" = auto ]; then
            uuid=@SCANNER_UUID@
        else
            valid_uuid "$uuid" || usage
        fi
        name=$3
        model=${4:-Canon MG6100 series}
        case "$name" in ''|*[[:cntrl:]]*) usage ;; esac
        case "$model" in *[[:cntrl:]]*) usage ;; esac
        [ "${#name}" -le 63 ] && [ "${#model}" -le 252 ] || usage
        name=${name%' (AirPrint)'}
        suffix=' (AirScan)'
        case "$name" in
            *"$suffix") ;;
            *)
                limit=$((63 - ${#suffix}))
                if [ "${#name}" -gt "$limit" ]; then
                    # Keep the suffix inside the DNS-SD byte limit and end on a UTF-8 boundary.
                    name=$(printf '%s\n' "$name" | awk -v end="$limit" '
                        { while (end > 0 && substr($0, end+1, 1) ~ /[\200-\277]/) end--
                          print substr($0, 1, end) }')
                fi
                name=$name$suffix
                ;;
        esac
        name_replacement=$(xml_replacement "$name")
        model_replacement=$(xml_replacement "$model")
        sed -e "s|@SCANNER_UUID@|$uuid|" \
            -e "/<name>/s|@DISPLAY_NAME@|$name_replacement|" \
            -e "/<txt-record>ty=/s|@PRINTER_MODEL@|$model_replacement|" \
            "$repo/config/mg6150-airscan.service.in"
        ;;
    *) usage ;;
esac
