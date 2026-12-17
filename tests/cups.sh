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
# Simulate the previous 300 dpi, simplex setup on the same device.
driver=gutenprint.5.3://bjc-PIXMA-MG6150/expert
/usr/lib/cups/driver/gutenprint.5.3 cat "$driver" > /tmp/old.ppd
lpadmin -p ci-printer -P /tmp/old.ppd -o Resolution=300dpi -o Duplex=None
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
  ATTR keyword requested-attributes printer-more-info,printer-info,printer-make-and-model,printer-commands,sides-default,sides-supported,urf-supported,printer-type,printer-supply-description,print-quality-supported,printer-resolution-default,printer-resolution-supported,media-type-supported,media-source-supported,media-default,print-color-mode-supported,job-presets-supported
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
grep -F 'sides-default (keyword) = two-sided-long-edge' /tmp/printer-attributes
grep -F 'sides-supported (1setOf keyword) = one-sided,two-sided-long-edge,two-sided-short-edge' /tmp/printer-attributes
grep -F 'media-default (keyword) = iso_a4_210x297mm' /tmp/printer-attributes
grep -F 'print-quality-supported (1setOf enum) = draft,normal,high' /tmp/printer-attributes
grep -F 'printer-resolution-default (resolution) = 600dpi' /tmp/printer-attributes
grep -F 'printer-resolution-supported (1setOf resolution) = 600dpi,300dpi' /tmp/printer-attributes
grep -F 'print-color-mode-supported (1setOf keyword) = monochrome,color' /tmp/printer-attributes
grep -F 'job-presets-supported (1setOf collection)' /tmp/printer-attributes > /tmp/presets
ppd=/etc/cups/ppd/ci-printer.ppd
# Only full media presets are advertised. IPP clients should see the same labels as the PPD.
sed -n 's|^\*APPrinterPreset [^/]*/\([^:]*\): .*\*MediaType .*|\1|p' "$ppd" > /tmp/preset-names
test "$(wc -l < /tmp/preset-names)" -eq 13
while IFS= read -r label; do
    grep -Fq "preset-name=$label print-color-mode=" /tmp/presets || {
        printf 'Missing AirPrint preset %s\n' "$label" >&2
        cat /tmp/presets >&2
        exit 1
    }
done < /tmp/preset-names
grep -Fq 'preset-name=Document - Glossy High (IJ Match) print-color-mode=color print-quality=high sides=one-sided media-col={media-type=photographic-glossy media-source=rear}' /tmp/presets
grep -Fq 'preset-name=Document - Glossy II High (IJ Match) print-color-mode=color print-quality=high sides=one-sided media-col={media-type=photo-plus-gloss-2 media-source=rear}' /tmp/presets
grep -Fq 'preset-name=Glossy Photo - High (IJ Match) print-color-mode=color print-quality=high sides=one-sided media-col={media-type=photographic-glossy media-source=rear}' /tmp/presets
grep -Fq 'preset-name=Black & White Photo - High print-color-mode=monochrome print-quality=high sides=one-sided' /tmp/presets
grep -Fq 'preset-name=Fast Black & White print-color-mode=monochrome print-quality=draft sides=one-sided' /tmp/presets
grep -E 'urf-supported .*[, ]RS600(,|$)' /tmp/printer-attributes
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

# Capture the scheduler's actual output in the isolated container. Neither
# the LPD backend nor the ink refresh helper may contact a physical printer.
grep -Fq 'application/vnd.cups-raster 100 rastertomg6100"' "$ppd"
printf '#!/bin/sh\nexit 0\n' > /usr/lib/cups/filter/canon-ink-levels
cat > /usr/lib/cups/backend/lpd <<'CAPTURE'
#!/bin/sh
set -eu
cat > /tmp/printing
mv /tmp/printing /tmp/printed
CAPTURE
chmod 0755 /usr/lib/cups/backend/lpd
print_job() {
    printf 'Checking %s through IPP\n' "$1"
    rm -f /tmp/printed
    cat > /tmp/job.test <<JOB
{
  OPERATION Print-Job
  GROUP operation-attributes-tag
  ATTR charset attributes-charset utf-8
  ATTR language attributes-natural-language en
  ATTR uri printer-uri \$uri
  ATTR name requesting-user-name ci-client
  ATTR mimeMediaType document-format $2
  GROUP job-attributes-tag
  $4
  FILE $3
  STATUS successful-ok
}
JOB
    ipptool -T 10 -t "$uri" /tmp/job.test
    for attempt in $(seq 1 100); do
        [ ! -f /tmp/printed ] || break
        sleep 0.1
    done
    tail -c 512 /tmp/printed | grep -aq '<ivec:operation>EndJob</ivec:operation>'
    header=$(od -An -v -N 1200 -tx1 /tmp/printed | tr -d '[:space:]')
    shift 4
    for command do
        case "$header" in
            *"$command"*) ;;
            *) printf 'Missing Canon command %s.\n' "$command" >&2; exit 1 ;;
        esac
    done
}

pdf=/usr/share/cups/data/default-testpage.pdf
print_job 'default duplex' application/pdf "$pdf" '' 1b28240900010002000000000002 1b2864040002580258 1b284c0400434d594b
print_job 'fast pigment black' application/pdf "$pdf" '
  ATTR enum print-quality 3
  ATTR keyword print-color-mode monochrome
  ATTR keyword sides one-sided' 1b28640400012c012c 1b284c01004b
print_job 'glossy document' application/pdf "$pdf" '
  ATTR name APPrinterPreset DocumentGlossyIJ' 1b2864040002580258 1b28630300300503 1b286c0300340500 1b284c0500434d596b48
print_job 'Glossy II document' application/pdf "$pdf" '
  ATTR name APPrinterPreset DocumentGlossy2IJ' 1b2864040002580258 1b28630300301d03 1b286c0300342300 1b284c0500434d596b48
# A photo media request without sides must override the document default.
/usr/sbin/cupsfilter -p "$ppd" -m image/urf -o sides=one-sided -o media=w288h432 "$pdf" \
    > /tmp/photo.urf 2> /tmp/urf.log || { tail -30 /tmp/urf.log >&2; exit 1; }
print_job 'glossy Apple Raster' image/urf /tmp/photo.urf '
  ATTR enum print-quality 5
  ATTR collection media-col {
    MEMBER keyword media-type photographic-glossy
    MEMBER keyword media-source rear
    MEMBER collection media-size {
      MEMBER integer x-dimension 10160
      MEMBER integer y-dimension 15240
    }
  }' 1b2864040002580258 1b28630300300503 1b286c0300340500 1b284c0500434d596b48
print_job 'printable disc hub' application/pdf "$pdf" '
  ATTR enum print-quality 5
  ATTR keyword sides one-sided
  ATTR collection media-col {
    MEMBER keyword media-source cd
    MEMBER keyword media-type disc-compat-hub
    MEMBER collection media-size {
      MEMBER integer x-dimension 11606
      MEMBER integer y-dimension 11606
    }
  }' 1b28630300300c03 1b286c03003a1200

# A client without a local account can still submit a held job.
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
