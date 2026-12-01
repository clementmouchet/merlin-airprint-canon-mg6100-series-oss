# AirPrint bridge on the ASUS RT-AX86U

> **Archived plan.** This document records the original Entware trial and the early manual deployment. Use the current
> guides for installation, maintenance, and
> removal. [Installation](../README.md#install) · [Troubleshooting and recovery](manual-recovery.md)

## Target

Run one AirPrint queue on the existing Asuswrt-Merlin router. The Canon PIXMA MG6150 stays on Wi-Fi in the other room.
It already works as a Gutenprint destination at `lpd://PRINTER_IP/auto`. The bridge should appear in the built-in Print
menu on iPhone, iPad, and Mac. The first milestone is a colour PDF and a photo printed from an iPhone with the Mac off.

```text
Apple device ── Bonjour discovery + IPP print job ──> RT-AX86U
                                                    CUPS + filters + Gutenprint
                 Canon MG6150 <── LPD over Wi-Fi ───┘
```

Use a USB stick for Entware packages, logs, temporary files, and the queue spool. Reuse Merlin’s Avahi daemon to publish
one Bonjour service if the installed firmware supports it. In that configuration, `cupsd` is the only additional
resident daemon. The filters run on demand.

[Asuswrt-Merlin Entware guide](https://github.com/Asuswrt-Merlin/asuswrt-merlin.ng/wiki/Entware) · [Existing MG6100 driver and tested LPD route](https://github.com/clementmouchet/canon-pixma-mg6100-series-oss#print) · [Gutenprint model list](https://gimp-print.sourceforge.io/p_Supported_Printers.php)

## Hardware test status

- Merlin 388.13_0 mounted the Kingston as journaled ext4 at `/tmp/mnt/entware`. Entware provides `/opt` and the USB
  startup integration. The active print stack runs in a Debian Bookworm ARM64 chroot at
  `/opt/var/lib/merlin-airprint/rootfs` and occupies about 230 MB.
- The Entware trial printed a pre-rendered A4 colour page. Its native PDF and Apple Raster paths failed, and its CUPS
  and Ghostscript builds lack later security fixes. Debian uses CUPS `2.4.2-3+deb12u10`, cups-filters
  `1.28.17-3+deb12u2`, Ghostscript `10.0.0~dfsg-11+deb12u9`, and Gutenprint
  `5.3.4.20220624T01008808d602-1`. [Entware libcupsfilters recipe](https://github.com/Entware/rtndev/blob/master/libcupsfilters/Makefile) · [Debian CUPS security status](https://security-tracker.debian.org/tracker/source-package/cups)
- `mg6150-airprint` uses the Canon's DHCP reservation and LPD queue `auto`. The router converted PDF, 300 dpi sRGB Apple
  Raster, and JPEG to Canon print data. Debian CUPS is reachable on the main LAN and keeps administration local. Merlin
  Avahi publishes **Canon PIXMA MG6150 (AirPrint)**. A Mac discovered the service, validated all three advertised
  formats over IPP, and submitted a native PDF that completed with one impression.
- The [service helper](scripts/merlin-airprint-service.sh) is installed as `/opt/etc/init.d/S61merlin-airprint`. Run
  `sh /opt/etc/init.d/S61merlin-airprint status` over router SSH to check it. Use `stop` to withdraw the announcement
  and stop the scheduler. Automatic startup is pending the iPhone print test. Debian's CUPS config, spool, and logs are
  inside the chroot under `/etc/cups`, `/var/spool/cups`, and `/var/log/cups`.

Rebuild the Debian package image with
`docker build --pull --platform linux/arm64 -t merlin-airprint-canon-mg6100-series-oss:bookworm .`. The Entware trial
and AirPrint configuration references follow below.

## 1. Record the starting state

- Record the exact Merlin build, kernel architecture, router LAN address and subnet, and the Canon’s IP address. Reserve
  the Canon’s address in Merlin’s DHCP settings. Keep its LPR protocol enabled and use its existing Wi-Fi connection.
  Check that the Mac’s current Wi-Fi queue can still print a test page.
- Use LAN-only SSH to collect a baseline. Record memory, storage mounts, and listeners, especially TCP 631 and UDP 5353.
  Note the firmware’s mDNS process and whether it already serves anything on the main LAN. Test with the Apple client
  and printer on the main LAN for the first pass.
- Back up the router configuration and record the existing `/jffs/scripts` entries before using Merlin’s add-on setup.

If needed, enable SSH under **Administration → System → Service → Enable SSH → LAN
only**. [ASUS SSH setup](https://www.asus.com/support/faq/1048201/)

From the Mac on the main LAN, run the baseline check over SSH. Adjust the username and address for a different router.
Use `ssh -p PORT` if the router uses a custom SSH port. The script reports the current state without changing the
router. Keep the output private because it includes LAN details.

```sh
ssh USER@ROUTER 'sh -s' < scripts/router-preflight.sh
```

The selected stick for this setup is the Kingston DataTraveler that appears as `8GB` on the Mac. It arrived as FAT32
with about 7.2 GiB free. After ejecting it from the Mac, plug it into the router and rerun the preflight to identify its
router-side mount. Use `fd` in `amtm` to format that stick as ext4 once you have confirmed it can be erased. Formatting
erases all data on the selected stick.

[ASUS RT-AX86U specifications](https://www.asus.com/networking-iot-servers/wifi-6/all-series/rt-ax86u/techspec/) · [Merlin USB formatting guide](https://github.com/Asuswrt-Merlin/asuswrt-merlin.ng/wiki/Disk-formatting) · [Canon network settings manual](https://files.canon-europe.com/files/soft39403/Manual/Canon%20MG6100%20EN.pdf#page=856)

## 2. Install the smallest Entware print stack

Enable Merlin’s JFFS custom scripts under **Administration → System** and use `amtm`. Select an ext4-formatted spare USB
stick and `ep` for Entware. Select the 64-bit feed if `uname -m` reports `aarch64` and `amtm` offers it. Confirm `/opt`
resolves to that stick and has space before installing anything. Check the actual feed in `/opt/etc/opkg.conf` or its
included feed files.

```sh
readlink -f /opt
df -h /opt
/opt/bin/opkg update
/opt/bin/opkg info cups cups-filters gutenprint ghostscript
```

| Package        | Job                                                                                                                                                       |
|----------------|-----------------------------------------------------------------------------------------------------------------------------------------------------------|
| `cups`         | One IPP queue, scheduler, LPD backend and test tools. The checked build is 2.2.12-2a.                                                                     |
| `cups-filters` | Converts incoming PDF, Apple Raster and other supported inputs to CUPS Raster. The Entware 2.0.1 package ships the `universal` filter and its MIME rules. |
| `gutenprint`   | Converts CUPS Raster to Canon print data. The feed includes 5.3.5 and its model generator.                                                                |
| `ghostscript`  | Supplies rendering devices used by the filter pipeline. Verify the installed build’s devices with `/opt/bin/gs -h`.                                       |

Install these four explicitly with `/opt/bin/opkg install cups cups-filters gutenprint ghostscript` and let `opkg`
resolve their libraries. The four packages account for roughly 73 MB of installed files before dependencies and print
jobs. The Entware `airprint` metapackage also pulls in a PDF virtual printer and Python bindings, so use the explicit
list for this build. Keep the existing firmware Avahi as the only mDNS process for the preferred setup. Entware
libraries can be installed as dependencies without starting their daemons.

Inspect the installed service scripts before enabling startup. The checked CUPS package has `/opt/etc/init.d/S60cupsd`
with startup enabled by default and a loopback-only listener in its shipped config. After installation, verify the real
listeners and keep CUPS in manual test mode until the queue and LAN access have been verified. Check the CUPS service
user, group, and filesystem access if the standalone packages report permissions errors. Use the service account
expected by the package and confirm filters can write only to their working locations. Record resolved package versions
for the next chat.

[Entware AArch64 package list](https://bin.entware.net/aarch64-k3.10/Packages.html) · [Entware package metadata](https://bin.entware.net/aarch64-k3.10/Packages.gz) · [OpenPrinting CUPS Filters 2.0.1](https://github.com/OpenPrinting/cups-filters/tree/2.0.1)

## 3. Prove the printer backend and format conversion

1. Check that the router can reach the reserved Canon address and that the printer accepts TCP 515. A connection check
   from the router to the printer tests the right path. Enable LPR on the Canon if needed.
2. Keep CUPS on loopback, start it manually using the installed service script, and list the available drivers. Select
   the exact URI reported for `bjc-MG6100-series` or `bjc-PIXMA-MG6150`. Prefer the simplified driver variant when both
   are present. Use ordinary A4 paper and a standard colour mode for the first print. Gutenprint lists this family as
   experimental, so paper sizes, duplex, and photo settings need physical verification.
3. Create one queue with an unambiguous display name. Substitute the reserved address and actual driver URI. These
   commands assume the Entware layout above. Verify paths on the router first.

```sh
/opt/sbin/lpinfo -h localhost -m | grep -Ei 'MG6100|MG6150'

PRINTER_IP='REPLACE_WITH_RESERVED_CANON_IP'
MODEL='REPLACE_WITH_EXACT_DRIVER_URI_FROM_LPINFO'
/opt/sbin/lpadmin -h localhost -p mg6150-airprint -E \
  -D 'Canon PIXMA MG6150 (AirPrint)' \
  -v "lpd://$PRINTER_IP/auto" -m "$MODEL" \
  -o printer-is-shared=false
```

4. Submit a small A4 PDF locally and check that it physically prints before adding LAN access. Verify that both
   `application/pdf` and `image/urf` have a complete filter chain for this queue. Repeat with `image/jpeg` if expected
   to be advertised. If `gs -h` lists `appleraster`, generate a small Apple Raster fixture with
   `gs -dSAFER -dBATCH -dNOPAUSE -sDEVICE=appleraster -r300 -sOutputFile=onepage-a4.urf onepage-a4.pdf` from a test
   directory on USB. The bundled `onepage-a4.pdf` on this Entware build is gzip-compressed. The example below prepares
   that sample for PDF testing. Use the corresponding MIME type and fixture for other formats.

```sh
QUEUE=mg6150-airprint
MIME=application/pdf
PPD="/opt/etc/cups/ppd/$QUEUE.ppd"
TEST_DIR=/opt/var/tmp/merlin-airprint
mkdir -p "$TEST_DIR"
FIXTURE="$TEST_DIR/onepage-a4.pdf"
gzip -dc /opt/share/cups/ipptool/onepage-a4.pdf > "$FIXTURE"
/opt/sbin/cupsfilter --list-filters -p "$PPD" -e \
  -i "$MIME" -m "printer/$QUEUE" "$FIXTURE"
/opt/sbin/cupsfilter -p "$PPD" -e \
  -i "$MIME" -m "printer/$QUEUE" "$FIXTURE" > /dev/null
```

Then send actual IPP test jobs using the declared input MIME types and compare the printouts. Confirm the printer sees
the jobs finish. A filter listing, successful exit, or accepted queue entry is an intermediate check. If conversion
fails, inspect the configured CUPS paths, the shipped `cupsfilters-universal.convs` and Gutenprint filter, the
Ghostscript devices and the CUPS error log. Prefer fixing the packaged conversion path before considering extra
components.

[CUPS queue administration](https://www.cups.org/doc/admin.html) · [cupsfilter manual](https://www.cups.org/doc/man-cupsfilter.html) · [ipptool manual](https://www.cups.org/doc/man-ipptool.html)

## 4. Share one IPP queue on the main LAN

Use the installed `cupsd.conf` and `cups-files.conf` as starting points. Save copies under `/opt`. Confirm actual file
and socket paths from the package and service script.

- Set `Listen` to the main LAN IPv4 address on TCP 631 plus loopback and the existing local socket. Check that the port
  is free. Restrict printer access to the trusted subnet and local client. Keep CUPS’s administrative locations,
  including `/admin/conf` and `/admin/log`, local-only and preserve the package’s IPP authentication policy for
  administrative operations. Administer over LAN SSH and the local CUPS client. Keep the CUPS web interface off, and
  keep TCP 631 private to the home LAN.
- Set `DefaultShared No` and share only `mg6150-airprint` with `lpadmin -p mg6150-airprint -o printer-is-shared=true`.
  For the firmware Avahi route set `BrowseLocalProtocols none` so the static service below is the sole publisher. Verify
  that the shared queue accepts remote IPP with this combination on the installed build before publishing it.
- Verify `RequestRoot` and `TempDir` in `cups-files.conf` resolve to writable, USB-backed directories. Set
  `PreserveJobFiles No`, use a short job history, and retain small rotating logs with `LogLevel warn`. Temporary debug
  logging is useful for a single failing test. Start with a queue cap such as `MaxJobsPerPrinter 5` and low-priority
  filter processes such as `FilterNice 10`, subject to the installed version. A single physical queue already serialises
  delivery. Use `FilterLimit` only if load testing shows a benefit. It limits CUPS filter cost. Spool space and the size
  of a single print job need separate checks.
- Run `/opt/sbin/cupsd -t` against the active config before restarting. From the Mac on the trusted LAN inspect the
  actual queue with `Get-Printer-Attributes`. Look at `document-format-supported`, `urf-supported` where present,
  colour, media and sides. Check that ordinary print submissions work remotely and administrative access is restricted.
  Check guest isolation separately if a guest network is enabled.

```sh
# Run on the router or a LAN test client with CUPS tools.
ROUTER_LAN_IP='REPLACE_WITH_ROUTER_LAN_IP'
IPP_URI="ipp://$ROUTER_LAN_IP:631/printers/mg6150-airprint"
ipptool -tv "$IPP_URI" get-printer-attributes.test
```

On the router the IPP tool and test definitions can be addressed explicitly as `/opt/bin/ipptool` and
`/opt/share/cups/ipptool/get-printer-attributes.test`. The Entware feed’s CUPS release is from the 2.2 series. Review
its build and patch provenance before leaving it running on the gateway. Prefer a separate host with a maintained print
stack if the available router package is unsuitable.

[CUPS scheduler configuration](https://apple.github.io/cups/doc/man-cupsd.conf.html) · [CUPS spool and filesystem configuration](https://openprinting.github.io/cups/doc/man-cups-files.conf.html) · [CUPS 2.2.12 upstream release](https://github.com/apple/cups/releases/tag/v2.2.12)

## 5. Publish AirPrint through Merlin’s Bonjour daemon

Merlin’s source configures its Avahi service directory as `/tmp/avahi/services`. Confirm the directory and running
daemon on this RT-AX86U build. Use one static definition after the IPP and format tests pass. Keep the source definition
on USB and copy it to the live directory atomically with the `.service` suffix. Verify with the installed Avahi build
whether the new file is picked up automatically. Use its supported static-service reload if needed.

The service uses `_ipp._tcp` with subtype `_universal._sub._ipp._tcp` and points to `printers/mg6150-airprint` at
TCP 631. Derive `pdl` and `URF` from the actual capabilities of the tested receiving and rendering pipeline. Obtain
valid URF tokens from the IPP attributes or probe the supported Apple Raster combinations directly before selecting the
tokens. A placeholder, a fabricated URF list or a format without a successful test can make the queue appear in the
picker while jobs fail. The XML below is a template to fill in before use.

```xml
<?xml version="1.0" standalone="no"?>
<!DOCTYPE service-group SYSTEM "avahi-service.dtd">
<service-group>
  <name>Canon PIXMA MG6150 (AirPrint)</name>
  <service>
    <type>_ipp._tcp</type>
    <subtype>_universal._sub._ipp._tcp</subtype>
    <port>631</port>
    <txt-record>txtvers=1</txt-record>
    <txt-record>qtotal=1</txt-record>
    <txt-record>rp=printers/mg6150-airprint</txt-record>
    <txt-record>ty=Canon PIXMA MG6150</txt-record>
    <txt-record>pdl=REPLACE_WITH_VERIFIED_MIME_LIST</txt-record>
    <txt-record>URF=REPLACE_WITH_VERIFIED_URF_TOKENS</txt-record>
  </service>
</service-group>
```

Add capability TXT fields only when verified, for example colour. If firmware Avahi cannot publish the service, inspect
UDP 5353 and the installed Merlin configuration first. An Entware Avahi daemon bound to the trusted LAN is the fallback
only if it can be the sole mDNS responder or a supported handoff has been verified. Validate Bonjour discovery from the
Mac and query IPP using the hostname returned in the service record. If CUPS rejects that hostname, add that exact name
as a `ServerAlias`. Finish by printing from an iPhone.

```sh
# Run on the Mac on the same LAN.
dns-sd -B _ipp._tcp,_universal local.
dns-sd -L 'Canon PIXMA MG6150 (AirPrint)' _ipp._tcp local.
```

[Merlin Avahi build and service directory](https://github.com/Asuswrt-Merlin/asuswrt-merlin.ng/blob/main/release/src/router/Makefile#L8363-L8396) · [Merlin mDNS lifecycle](https://github.com/Asuswrt-Merlin/asuswrt-merlin.ng/blob/main/release/src/router/rc/services.c#L7822-L8075) · [Apple AirPrint deployment guidance](https://developer.apple.com/videos/play/wwdc2016/725/) · [OpenPrinting AirPrint TXT implementation](https://github.com/OpenPrinting/ipp-usb/blob/master/ipp.go) · [Avahi service XML format](https://manpages.debian.org/bookworm/avahi-daemon/avahi.service.5.en.html)

## 6. Enable startup after validation

- Use the start/stop integration generated by `amtm` and inspect `/opt/etc/init.d/rc.unslung`. Keep one owner of CUPS
  startup. Add a small, idempotent helper to publish the service file only after USB-backed `/opt`, the LAN address, the
  queue, and firmware Avahi are available. Treat a missing stick or failed CUPS startup as a reason to leave the
  announcement unpublished.
- Keep `/jffs/scripts` changes limited to the hooks needed to connect the helper to Merlin. Merge with existing hooks.
  Merlin’s `post-mount` and `unmount` receive the mount path as their first argument. Guard on the Entware mount. Remove
  the announcement before stopping CUPS or unmounting the stick. If the installed firmware clears `/tmp/avahi/services`
  during mDNS restarts, test a guarded `avahi-daemon.postconf` hook to replay the static record. The hook must also
  tolerate Avahi starting before Entware, with the normal Entware startup publishing later.
- Reboot once and check that the same queue appears exactly once. Exercise a controlled stop and restart, then confirm
  the Linux package/service state and Bonjour announcement agree. Keep a copy of the tested configuration and observed
  paths on another machine for recovery.

[Merlin user script lifecycle](https://github.com/Asuswrt-Merlin/asuswrt-merlin.ng/wiki/User-scripts) · [Entware startup script](https://github.com/Entware/rtndev/blob/master/entware-opt/files/rc.unslung)

## 7. Acceptance and rollback

| Test          | Pass condition                                                                                                                                                                                                                |
|---------------|-------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| Connectivity  | Router reaches the Canon’s reserved Wi-Fi address on TCP 515. A supported Apple device reaches the router’s IPP port on the main LAN.                                                                                         |
| Real printing | iPhone or iPad prints a small PDF and a colour photo from the native Print sheet with the Mac off. Check correct colours, page count and scale. Try a multipage PDF and grayscale as follow-ups.                              |
| Load          | Compare `MemAvailable`, CPU load, LAN latency and free space on `/opt` before, during and after the photo and multipage tests. The router stays responsive, jobs finish, memory recovers and completed spool data is cleared. |
| Recovery      | The queue survives one router reboot. A printer sleep/wake test completes or reports a clear printer error that can be retried. Stopping the bridge withdraws its announcement.                                               |
| Exposure      | TCP 631 is limited to the trusted LAN and the router has one mDNS responder. The bridge is absent from isolated guest devices where guest isolation is enabled.                                                               |

If the test causes routing or print reliability problems, withdraw the service file, stop `cupsd` using the installed
service script, disable its startup entry, and remove only the bridge’s additions to the Merlin hooks. Keep the USB
stick and backed-up config for diagnosis. Use the existing Linux VM as the same-software reference if Entware cannot
render a format. A dedicated Pi can run that Linux stack independently of the router if needed.

### Handoff checklist

- [ ] Exact Merlin build and Entware feed recorded.
- [ ] Router LAN address, Canon DHCP reservation, package versions and available USB space recorded privately.
- [ ] Local LPD queue prints PDF and Apple Raster before discovery is enabled.
- [ ] IPP capability report and Bonjour TXT agree.
- [ ] Native iPhone PDF and photo print, load measurements and reboot check pass.
