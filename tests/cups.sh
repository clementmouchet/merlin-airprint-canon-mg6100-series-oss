#!/bin/sh
set -eu
export LC_ALL=C

if [ "${AIRPRINT_TEST_CONTAINER-}" != 1 ] || [ ! -f /.dockerenv ] || [ ! -d /bundle/config ]; then
    printf 'Run the CUPS checks in the isolated container via tests/run.sh.\n' >&2
    exit 2
fi

scheduler=/usr/local/libexec/merlin-airprint/cupsd
version=$(dpkg-query -W -f='${Version}' cups-daemon)
test -x "$scheduler"
test "$(cat "$scheduler.debian-version")" = "$version"
test "$(dpkg-query -W -f='${Version}' libcups2)" = "$version"

cp /bundle/config/cups-files.conf /etc/cups/cups-files.conf
sh /bundle/scripts/render-config.sh loopback > /etc/cups/cupsd.conf
install -m 0755 /bundle/scripts/canon-ink-levels /usr/lib/cups/filter/canon-ink-levels
install /bundle/scripts/canon-lpd /usr/lib/cups/backend/canon-lpd
chmod --reference=/usr/lib/cups/backend/lpd /usr/lib/cups/backend/canon-lpd
mkdir -p /run/cups
"$scheduler" -t
"$scheduler" -f &
daemon=$!
cleanup_scheduler() {
    result=$?
    if [ "$result" -ne 0 ] && [ -r /var/log/cups/error_log ]; then
        tail -n 35 /var/log/cups/error_log >&2
    fi
    kill "$daemon" 2>/dev/null || :
}
trap cleanup_scheduler EXIT
for attempt in 1 2 3 4 5; do
  test -S /run/cups/cups.sock && break
  sleep 1
done
test -S /run/cups/cups.sock
export CUPS_SERVER=/run/cups/cups.sock

print_stack=$(dpkg-query -W -f='${Package}\t${Version}\n' cups-daemon cups-filters printer-driver-gutenprint ghostscript |
    sh /bundle/scripts/render-config.sh print-stack)
printf '%s\n' "$print_stack" | grep -E '^CUPS [0-9.]+ \+ cups-filters [0-9.]+ \+ Gutenprint [0-9.]+ \+ Ghostscript [0-9.]+$'
configure_queue() {
    AIRPRINT_QUEUE=ci-printer AIRPRINT_NAME='Canon CI fixture' AIRPRINT_RESOURCE=print AIRPRINT_STACK="$print_stack" \
        sh /bundle/scripts/configure-queue.sh 192.0.2.30 unshared
}
configure_queue
configure_queue
lpstat -v ci-printer | grep -Fx 'device for ci-printer: canon-lpd://192.0.2.30/print'
cat > /tmp/printer-attributes.test <<'IPP_TEST'
{
  NAME "Read installed printer metadata and capabilities"
  OPERATION Get-Printer-Attributes
  GROUP operation-attributes-tag
  ATTR charset attributes-charset utf-8
  ATTR language attributes-natural-language en
  ATTR uri printer-uri $uri
  ATTR keyword requested-attributes printer-more-info,printer-info,printer-make-and-model,printer-commands,sides-default,sides-supported,urf-supported,printer-type,printer-supply-description
  STATUS successful-ok
  EXPECT printer-more-info OF-TYPE uri
  EXPECT printer-make-and-model OF-TYPE text
  DISPLAY printer-more-info
}
IPP_TEST
uri=ipp://127.0.0.1:631/printers/ci-printer
ipptool -T 5 -tv "$uri" \
  /tmp/printer-attributes.test > /tmp/printer-attributes || { cat /tmp/printer-attributes; exit 1; }
grep -F 'printer-info (textWithoutLanguage) = Canon CI fixture' /tmp/printer-attributes
gutenprint_version=$(printf '%s\n' "$print_stack" | sed -n 's/.* + Gutenprint \([0-9.]*\) + .*/\1/p')
ppd_stack=$(printf '%s\n' "$print_stack" | sed 's/ + Gutenprint [0-9.]*//')
expected_model="Canon PIXMA MG6150 - CUPS+Gutenprint v$gutenprint_version ($ppd_stack)"
actual_model=$(sed -n 's/^[[:space:]]*printer-make-and-model (textWithoutLanguage) = //p' /tmp/printer-attributes)
if [ "$actual_model" != "$expected_model" ]; then
    printf 'Expected installed model %s, got %s.\n' "$expected_model" "$actual_model" >&2
    exit 1
fi
printf 'Installed model %s\n' "$actual_model"
grep -F 'printer-commands (keyword) = ReportLevels' /tmp/printer-attributes
grep -F 'sides-default (keyword) = one-sided' /tmp/printer-attributes
grep -F 'sides-supported (1setOf keyword) = one-sided,two-sided-long-edge,two-sided-short-edge' /tmp/printer-attributes
grep -E 'urf-supported .*[, ]DM1(,|$)' /tmp/printer-attributes
urf=$(awk '/^[[:space:]]*urf-supported \([^)]*\) = / { print $NF; exit }' /tmp/printer-attributes)
printer_type=$(awk '/^[[:space:]]*printer-type \(enum\) = / { print $NF; exit }' /tmp/printer-attributes)
sh /bundle/scripts/render-config.sh bonjour 00000000-0000-4000-8000-000000000000 \
  router 192.0.2.30 ci-printer 'Canon CI fixture' "$urf" "$printer_type" \
  'Canon MG6120 & Series' '(Canon MG6120 & Series)' > /tmp/bonjour.service
grep -Fx '    <txt-record>product=(Canon MG6120 &amp; Series)</txt-record>' /tmp/bonjour.service
grep -Fx '    <txt-record>ty=Canon MG6120 &amp; Series</txt-record>' /tmp/bonjour.service
grep -F '<txt-record>Duplex=T</txt-record>' /tmp/bonjour.service
grep -F "<txt-record>URF=$urf</txt-record>" /tmp/bonjour.service
grep -F "<txt-record>printer-type=$(printf '0x%X' "$printer_type")</txt-record>" /tmp/bonjour.service
grep -F '<txt-record>printer-state=3</txt-record>' /tmp/bonjour.service
grep -F '<txt-record>air=none</txt-record>' /tmp/bonjour.service
grep -A1 -F '<type>_printer._tcp</type>' /tmp/bonjour.service | grep -F '<port>0</port>'
grep -F 'printer-more-info (uri) = http://192.0.2.30/' /tmp/printer-attributes

# Render through the real filter because Gutenprint checks the PPD's version prefix.
ppd=/etc/cups/ppd/ci-printer.ppd
if ! /usr/sbin/cupsfilter -p "$ppd" -m application/vnd.cups-raster -o Resolution=300dpi \
        /usr/share/cups/data/default-testpage.pdf > /tmp/sample.raster 2> /tmp/raster.log ||
    ! PPD="$ppd" /usr/lib/cups/filter/rastertogutenprint.5.3 1 root 'Model validation' 1 '' \
        /tmp/sample.raster > /tmp/sample.prn 2> /tmp/gutenprint.log; then
    tail -n 30 /tmp/raster.log /tmp/gutenprint.log >&2
    exit 1
fi
test -s /tmp/sample.prn
printf 'Gutenprint rendered a document with the versioned PPD.\n'

# Hold the document so the test only exercises IPP submission in this container.
client=airprint-client
if getent passwd "$client" >/dev/null; then
  printf 'The CI print client must have no local account.\n' >&2
  exit 1
fi
lpadmin -p ci-printer -o job-hold-until-default=indefinite
sed 's/\$user/$client/g' /usr/share/cups/ipptool/create-job.test > /tmp/print-submission.test
ipptool -T 5 -t -d "client=$client" -d filetype=application/pdf \
  -f /usr/share/cups/data/default-testpage.pdf "$uri" /tmp/print-submission.test
LC_ALL=C lpstat -W not-completed -l -o ci-printer | awk -v owner="$client" '
  $2 == owner { submitted=1 }
  $1 == "Alerts:" && $2 == "job-hold-until-specified" { held=1 }
  END { exit !(submitted && held) }
'
kill -0 "$daemon"
LC_ALL=C lpstat -r | grep -Fx 'scheduler is running'

# Simulate two Canon readings through CUPS and exercise the wrapper directly.
export BACKEND_TRACE=/tmp/canon-backend-trace
cat > /usr/lib/cups/backend/lpd <<'LPD_FIXTURE'
#!/bin/sh
set -eu
test "$DEVICE_URI" = lpd://192.0.2.30/print
# Ignore empty command jobs from the scheduler.
[ -n "${BACKEND_TRACE-}" ] || exit 0
test "$#" -eq 5
test "$1" = 42
test "$2" = ci-user
test "$3" = 'CI job'
test "$4" = 1
test "$5" = 'media=A4 sides=one-sided'
read -r payload
test "$payload" = 'print data'
printf '%s\n' lpd >> "$BACKEND_TRACE"
exit "${LPD_EXIT:-0}"
LPD_FIXTURE
cat > /usr/lib/cups/filter/canon-ink-levels <<'INK_FIXTURE'
#!/bin/sh
set -eu
if [ "$#" -eq 1 ]; then
  test "$1" = --after-print
  printf '%s\n' refresh >> "$BACKEND_TRACE"
  exit "${INK_EXIT:-0}"
fi
test "$CONTENT_TYPE" = application/vnd.cups-command
case "$3" in
  'Ink report 1') black='Photo Black' ;;
  'Ink report 2') black='Pigment Black' ;;
  *) exit 1 ;;
esac
printf 'ATTR: marker-names="%s,Cyan"\n' "$black" >&2
INK_FIXTURE
for reading in 1 2; do
  submission=$(printf '#CUPS-COMMAND\nReportLevels\n' | LC_ALL=C lp -d ci-printer \
    -H immediate -o document-format=application/vnd.cups-command -o job-sheets=none,none \
    -t "Ink report $reading")
  job=$(printf '%s\n' "$submission" | awk '/^request id is / { print $4 }')
  test -n "$job"
  for attempt in 1 2 3 4 5; do
    if lpstat -W completed -o ci-printer | awk -v job="$job" '$1 == job { done=1 } END { exit !done }'; then
      break
    fi
    test "$attempt" -lt 5
    sleep 1
  done
done
ipptool -T 5 -tv "$uri" /tmp/printer-attributes.test > /tmp/printer-attributes ||
  { cat /tmp/printer-attributes; exit 1; }
test "$(grep -c 'printer-supply-description (' /tmp/printer-attributes)" -eq 1
grep -F 'printer-supply-description (1setOf textWithoutLanguage) = Pigment Black,Cyan' /tmp/printer-attributes

run_backend() {
  printf '%s\n' 'print data' | DEVICE_URI=canon-lpd://192.0.2.30/print \
    /usr/lib/cups/backend/canon-lpd 42 ci-user 'CI job' 1 'media=A4 sides=one-sided' \
    > /tmp/canon-backend-stdout
}
CONTENT_TYPE=application/pdf CUPS_FILETYPE=document run_backend
printf '%s\n' lpd refresh | cmp - "$BACKEND_TRACE"
test ! -s /tmp/canon-backend-stdout

: > "$BACKEND_TRACE"
if CONTENT_TYPE=application/pdf CUPS_FILETYPE=document LPD_EXIT=5 run_backend; then
  printf '%s\n' 'The print backend masked a failed LPD transfer.' >&2
  exit 1
else
  test "$?" -eq 5
fi
printf '%s\n' lpd | cmp - "$BACKEND_TRACE"

: > "$BACKEND_TRACE"
CONTENT_TYPE=application/vnd.cups-command CUPS_FILETYPE=document run_backend
CONTENT_TYPE=application/pdf CUPS_FILETYPE=job-sheet run_backend
printf '%s\n' lpd lpd | cmp - "$BACKEND_TRACE"

: > "$BACKEND_TRACE"
CONTENT_TYPE=application/pdf CUPS_FILETYPE=document INK_EXIT=1 run_backend
printf '%s\n' lpd refresh | cmp - "$BACKEND_TRACE"
