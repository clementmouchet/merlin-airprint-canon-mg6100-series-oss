# Troubleshooting and recovery

Use the installer for a new setup or an upgrade. This guide covers common failures and how to preserve an existing
setup before reinstalling. [Installation instructions](../README.md#install)

## Verified installation

The tested hardware is an ASUS RT-AX86U running AArch64 Asuswrt-Merlin 388.13_0 with a Canon PIXMA MG6150. The router
hosts Debian CUPS and Gutenprint on the Entware USB stick. Merlin’s built-in Avahi advertises the router’s AirPrint
queue, and CUPS sends jobs to the Canon over LPD. The router also runs AirSane and the SANE PIXMA backend for scanning.
The setup computer can be off during printing and scanning.

| Item                     | Where to find it                                                                                                            |
|--------------------------|-----------------------------------------------------------------------------------------------------------------------------|
| USB mount                | Run `readlink -f /opt` on the router. In the verified setup it resolves to `/tmp/mnt/entware/entware` on an ext4 USB stick. |
| Debian filesystem        | `/opt/var/lib/merlin-airprint/rootfs/`, with configuration under `etc/cups/` and logs under `var/log/cups/`                 |
| CUPS queue ID            | See `/opt/var/lib/merlin-airprint/queue-name`. Fresh installations use `merlin-airprint`.                                   |
| Service helper           | `/opt/etc/init.d/S61merlin-airprint`                                                                                        |
| Saved Bonjour definition | `/opt/var/lib/merlin-airprint/mg6150-airprint.service`                                                                      |
| Live Bonjour definition  | `/tmp/avahi/services/mg6150-airprint.service`, recreated by the helper when it publishes the queue                          |
| Scanner configuration    | `etc/sane.d/pixma.conf` and `etc/airsane/` inside the Debian filesystem |
| Scanner log              | `var/log/airsane.log` inside the Debian filesystem |
| Live scanner advertisement | `/tmp/avahi/services/mg6150-airscan.service`, published after a successful scanner check |

Set these variables in your **router SSH session** before running the router commands below. Set them again when opening
a new session.

```sh
base=/opt/var/lib/merlin-airprint
root=$base/rootfs
helper=/opt/etc/init.d/S61merlin-airprint
service=$base/mg6150-airprint.service
queue=$(cat "$base/queue-name")
lan_ip=$(nvram get lan_ipaddr)
uri="ipp://$lan_ip:631/printers/$queue"
```

## Read the logs

Run these commands in a **router SSH session**. Pick the log that matches the symptom.

```sh
logs=/opt/var/lib/merlin-airprint/rootfs/var/log
tail -n 60 "$logs/cups/merlin-startup.log"   # CUPS startup
tail -n 60 "$logs/cups/access_log"           # Incoming IPP requests
tail -n 60 "$logs/cups/error_log"            # CUPS and print backend errors
tail -n 60 "$logs/airsane.log"               # Scanner startup and errors
```

Use `tail -f` to watch a log while reproducing the problem. Collect the CUPS startup and AirSane logs before restarting
their services, since each startup opens a fresh file. A service that fails early may leave its log absent. For Bonjour
problems, check the service helper’s terminal output and follow the [AirPrint](#airprint-does-not-appear) or
[AirScan](#the-scanner-does-not-appear) discovery steps.

If installation fails, keep the output on the **setup computer**. The installer prints available CUPS log excerpts
before rolling back an incomplete installation. To save the output of an installation to `merlin-airprint-install.log`,
run this from the extracted bundle on the setup computer.

```sh
sh install-airprint.sh --router USER@ROUTER > merlin-airprint-install.log 2>&1
```

## The installer stops before setup

On the **setup computer**, run the read-only preflight from the extracted bundle or a checkout. It reports the router
architecture, mount layout, free space, print and discovery listeners, and boot hooks.

```sh
ssh USER@ROUTER 'sh -s' < scripts/router-preflight.sh
```

| Installer symptom                                    | What to check                                                                                                                                                                                                                                                                                                                                                           |
|------------------------------------------------------|-------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| SSH host key or authentication fails                 | Connect normally to verify the router’s host key. The installer requires working SSH key authentication and uses batch mode. For a custom port, use an SSH config alias with `--router`.                                                                                                                                                                                |
| No matching Canon or more than one match             | Enable Bonjour and LPR on the Canon and put the setup computer and Canon on the main LAN. If CUPS tools are available, run `ippfind -T 5 _printer._tcp --port 515 --print` on the setup computer. Use `--printer HOST_OR_IPV4` to select a printer directly. When using this override, pass `--resource LPD_QUEUE` if the LPD resource differs from the default `auto`. |
| Archive checksum fails                               | Verify the downloaded installer archive against its adjacent `.sha256` file as shown in the README. The installer also verifies the Debian archive inside the bundle. Re-download or re-extract from the verified release as needed.                                                                                                                                    |
| `/opt` is missing or the installer rejects the mount | Check that the USB stick is mounted as ext4 and that 64-bit Entware is installed. Check free space with `df -h /opt`. Leave room for both the staged archive and the unpacked filesystem.                                                                                                                                                                               |
| An installation exists, or TCP 631 is busy           | Check the preflight output for another CUPS instance. Disable a conflicting Entware print stack if you intend to replace it. To preserve a previous installation of this project, follow the [backup steps](#back-up-replace-or-roll-back).                                                                                                                             |
| `--enable-startup` is rejected                       | Enable Merlin’s custom JFFS scripts and configure amtm’s Entware hooks, or omit the flag and start the bridge manually after reboot.                                                                                                                                                                                                                                    |

## CUPS will not start

On the **router**, check the service and validate the configuration. If CUPS is stopped, try `sh "$helper" start` and
read its output. Check the logs if it still fails.

```sh
sh "$helper" status
chroot "$root" /usr/sbin/cupsd -t
tail -n 60 "$root/var/log/cups/merlin-startup.log"
tail -n 60 "$root/var/log/cups/error_log"
```

For a bind error, check TCP 631 with preflight and compare the LAN `Listen` address in `$root/etc/cups/cupsd.conf` with
the router’s current LAN address. If you changed the router’s LAN address, subnet, or Bonjour hostname, back up the
existing setup and rerun the installer to regenerate the LAN settings.

## AirPrint does not appear

Check whether the queue answers IPP on the router’s main LAN address. A successful scheduler status is only the first
check.

```sh
# On the router
chroot "$root" /usr/bin/ipptool -T 5 -tv "$uri" \
  /usr/share/cups/ipptool/get-printer-attributes.test
/usr/sbin/avahi-daemon --check
ls -l "$service" /tmp/avahi/services/mg6150-airprint.service
grep -E 'rp=|note=|adminurl=' "$service"
```

Expect `rp=printers/QUEUE_ID` and `note=via ROUTER_NAME` in the service file. Once IPP answers and Merlin’s Avahi is
running, run `sh "$helper" publish` on the router to restore the live record. This also helps if CUPS started before
Avahi after a reboot.

From a **Mac or Linux computer on the main LAN** with CUPS tools, browse for AirPrint and query IPP directly. In the
second command, use the URI shown by `printf '%s\n' "$uri"` in the router session.

```sh
ippfind -T 5 _ipp._tcp,_universal --print
ipptool -T 5 -tv 'ipp://ROUTER_LAN_IPV4:631/printers/QUEUE_ID' \
  /usr/share/cups/ipptool/get-printer-attributes.test
```

If direct IPP succeeds from the computer and browsing shows no router queue, check guest Wi-Fi, VLAN boundaries, and
client isolation for blocked Bonjour traffic. If browsing works but the advertised `.local` URI fails, check that the
client resolves that hostname and that it matches `ServerAlias` in `$root/etc/cups/cupsd.conf`. After both checks pass,
reopen the Print picker on the iPhone and look for the queue with the `via ROUTER_NAME` location.

## Jobs reach CUPS but do not print

If CUPS stops when a device sends a document, compare the CUPS access log at `$root/var/log/cups/access_log` with the
router’s kernel log from `dmesg`. A successful `Create-Job` followed by a scheduler crash during document submission can
indicate the shared printing regression in Debian CUPS `2.4.2-3+deb12u10`. Back up the installation and spool, then
install a current bundle with the OpenPrinting fixes. Verify with a small print from the affected
device. [Debian regression report](https://bugs.debian.org/1155899) · [Backup and replacement steps](#back-up-replace-or-roll-back)

On the **router**, check the queue state, Canon destination, and pending jobs.

```sh
chroot "$root" /usr/bin/lpstat -h /run/cups/cups.sock -p "$queue" -v
chroot "$root" /usr/bin/lpstat -h /run/cups/cups.sock -o "$queue"
tail -n 60 "$root/var/log/cups/error_log"
```

Compare the `canon-lpd://` destination with the Canon’s current IPv4 address and LPD resource. The Canon backend sends
the job using Debian’s LPD backend and then queries ink levels. Check that the printer is awake, on the main LAN, and
has LPR enabled on TCP 515. After fixing the printer or connection error, resume a disabled queue with
`chroot "$root" /usr/sbin/cupsenable -h /run/cups/cups.sock "$queue"`. Check pending jobs before sending another copy.

The installer discovers the Canon over Bonjour during setup and saves its IPv4 address. If the address changes, reserve
the new address in DHCP. Reinstall the bridge to update both printing and scanning. To update just printing, set the
destination and IPP webpage using the Canon’s new IPv4 address and confirmed LPD resource.

```sh
# On the router. Replace both values with the Canon’s current settings.
printer_ip=PRINTER_IPV4
resource=LPD_QUEUE
chroot "$root" /usr/sbin/lpadmin -h /run/cups/cups.sock -p "$queue" \
  -v "canon-lpd://$printer_ip/$resource" \
  -o "merlin-printer-webpage-default=http://$printer_ip/"
```

Back up the saved Bonjour definition, then edit its `adminurl` TXT record in `$service` to use the same
`http://PRINTER_IPV4/` address. Run `sh "$helper" publish`, check IPP again, and try a small print. You can also
reinstall to rerun discovery and regenerate the entire configuration. [Replacement steps](#back-up-replace-or-roll-back)

## The iPhone Web Page button opens the router

The installer advertises the Canon’s built-in webpage in Bonjour `adminurl` and configures CUPS to return that URL in
IPP `printer-more-info`. The iPhone’s **Web Page** button reads the IPP field.

If the button opens the router’s queue page, compare the running scheduler path and package versions on the **router**.

```sh
# Run after the helper reports CUPS is running.
pid=$(cat "$root/run/cups/cupsd.pid")
readlink "/proc/$pid/exe"
chroot "$root" /usr/bin/dpkg-query -W -f='${Package} ${Version}\n' cups-daemon libcups2
cat "$root/usr/local/libexec/merlin-airprint/cupsd.debian-version"
```

The helper uses the scheduler at `$root/usr/local/libexec/merlin-airprint/cupsd` when its version marker matches both
Debian CUPS packages. A version mismatch after an update makes the helper start Debian’s packaged scheduler. Install a
current bundle or rebuild one with matching packages to restore the CUPS fixes. [CUPS changes](../README.md#cups-changes)

Use the IPP query above to check `printer-more-info`. If CUPS returns the Canon’s old address, update the
queue and Bonjour record. [Change the printer address](#jobs-reach-cups-but-do-not-print)

## Ink estimates are missing or stale

The print backend queries the Canon’s six estimated ink levels after successful LPD transfers. The Canon can still be
physically printing when it accepts a transfer. If the printer does not answer the ink query, CUPS keeps its last
reading and the print job stays successful. Run a direct probe on the **router** to check the printer’s response
independently of CUPS.

```sh
# Use the IPv4 address from the queue’s canon-lpd:// URL.
printer_ip=PRINTER_IPV4
chroot "$root" /usr/lib/cups/filter/canon-ink-levels --probe "$printer_ip"
```

If the probe fails, check that the printer is awake, the address is correct, and the router can reach the printer on UDP
8611 (Canon BJNP). If it succeeds, run `sh "$helper" refresh-supplies` to queue a zero-page `ReportLevels` job. After it
completes, check the CUPS `error_log` and the IPP `marker-levels` or `printer-supply` attributes. If the job fails,
check that the queue is enabled and that `$root/etc/cups/ppd/$queue.ppd` lists `ReportLevels` in `cupsCommands`. CUPS
can show the last successful reading when the Canon is unavailable. On macOS, open **Print Center → Printer → Printer
Info → Supply Levels**.

## The scanner does not appear

Check that the Canon is awake and that your Mac and the Canon are on the router’s main LAN. The installer enables
scanning by default. If you installed with `--no-scan`, reinstall with scanning enabled.

On the **router**, retry scanner startup and check the log and Bonjour advertisement.

```sh
sh "$helper" status
sh "$helper" start-scanner
tail -n 60 "$root/var/log/airsane.log"
ls -l /tmp/avahi/services/mg6150-airscan.service
```

The startup helper publishes the scanner when AirSane can reach the Canon. If startup cannot find the Canon, check
that `$root/etc/sane.d/pixma.conf` points to its current IPv4 address and that the router can reach the scanner
over Canon BJNP on port 8612. If the helper reports that TCP 8090 is in use, check the router’s listeners with
`netstat -lntp`. [SANE PIXMA network documentation](https://www.sane-project.org/man/sane-pixma.5.html)

From the **Mac**, check the AirScan capabilities endpoint using the router hostname shown by the installer.

```sh
curl --fail --max-time 10 'http://ROUTER_BONJOUR_HOST.local:8090/eSCL/ScannerCapabilities'
```

If the hostname fails to resolve, repeat the check with the router’s LAN IPv4 address. If the endpoint returns XML,
reopen Image Capture and look under **Shared**. You can check Bonjour discovery with the following command.
Press **Control-C** to stop browsing.

```sh
dns-sd -B _uscan._tcp local.
```

Look for your Canon with a name ending in **(AirScan)** among the scanner advertisements. If it is missing, check that
Bonjour discovery passes between the Mac and the router.

Let the first scan after power-on finish calibrating before trying again. A direct SANE test took about 40 seconds
on a cold MG6150 and about six seconds once warm. Close other scanning apps if a transfer stalls and check the AirSane
log for BJNP timeouts. If the Canon keeps refusing new scan sessions, power-cycle it and retry from Image Capture
once it is idle.

Use `sh "$helper" stop-scanner` to stop scanning separately, or `sh "$helper" stop` to stop the entire bridge.

## The service disappears after a reboot

The installer starts the bridge immediately. By default, run `sh "$helper" start` on the router after each reboot.
Automatic startup uses amtm’s existing hooks and is enabled by `--enable-startup` during install. To troubleshoot
automatic startup, verify that the USB stick is mounted and check the hooks and the helper’s file mode.

```sh
readlink -f /opt
nvram get jffs2_scripts
ls -l /jffs/scripts/post-mount /jffs/scripts/services-stop \
  /opt/etc/init.d/rc.unslung "$helper"
```

When `jffs2_scripts` is `1` and the amtm hooks above are configured and executable, use `chmod 0755 "$helper"` to enable
automatic startup on an existing installation. After reboot, check `sh "$helper" status`, run the AirPrint discovery
check, and submit a small print. If scanning is enabled, verify it in Image Capture.
If CUPS is running and the live print advertisement is missing, run `sh "$helper" publish` once Avahi is ready.

## Stop the bridge before USB unmount

amtm’s existing `services-stop` hook handles normal shutdown. With `--enable-startup`, the installer also links
`/jffs/scripts/unmount` to `/opt/etc/init.d/S61merlin-airprint` when that hook path is unused. On the tested Merlin
firmware, the unmount hook runs before the router tries to eject USB storage during an upgrade or safe removal.
The helper stops printing and scanning when the partition being unmounted holds `/opt`. It records the result under
`merlin-airprint` in the router’s system log.
[Merlin user scripts](https://github.com/Asuswrt-Merlin/asuswrt-merlin.ng/wiki/User-scripts#unmount)

On an existing installation, the updated helper can be linked from `/jffs/scripts/unmount` if that path is unused.
The installer preserves custom unmount scripts. To integrate the bridge with one, add this block near the top of
the existing shell script, after its shebang.

```sh
if [ -x /opt/etc/init.d/S61merlin-airprint ]; then
    sh /opt/etc/init.d/S61merlin-airprint pre-unmount "${1-}" || :
fi
```

For manual operation, run `sh "$helper" stop` before ejecting the USB stick or upgrading the firmware.

## Uninstall the bridge

Keep the Entware USB stick mounted and let pending print and scan jobs finish. If you might restore this setup, save a copy of
the router files first. [Backup steps](#back-up-replace-or-roll-back)

Run the uninstaller on the **setup computer** with the same verified router SSH host key and key authentication used for
installation. From an extracted installer bundle, run the following command.

```sh
sh uninstall-airprint.sh --router USER@ROUTER
```

From a project checkout, use this command.

```sh
sh scripts/uninstall-airprint.sh --router USER@ROUTER
```

The uninstaller stops printing and scanning and withdraws their Bonjour advertisements before removing the Debian
filesystem, print and scanner settings, stored jobs and logs, queue identifier, saved print definition, and service
helper. It removes the project’s registered unmount link and preserves any custom unmount script. After uninstalling,
reopen the print picker or Image Capture to refresh discovery.

Add `--purge-backups` to either command to delete the timestamped `before-replacement-*` backups created by this guide.
Save a copy elsewhere first if you want to keep one. Both commands start the requested removal immediately.

## Back up, replace, or roll back

Keep the release archive and its checksum together. To preserve your working configuration, save the Debian filesystem,
Bonjour definition, `queue-name` file, and service helper. The Debian filesystem contains the persistent scanner
settings and scanner Bonjour template. Keep a private copy off the USB stick for recovery if it fails. Preserve
permissions and ownership when copying the backup, which can contain CUPS configuration, logs, and spool files.

To upgrade or reinstall after changing the router’s LAN settings, let active jobs finish and move the
existing installation aside on the **router**. The installer checks for existing files before uploading.

```sh
(
    set -eu
    sh "$helper" stop
    backup="$base/before-replacement-$(date +%Y%m%d-%H%M%S)"
    umask 077
    mkdir "$backup"
    for path in "$root" "$service" "$base/queue-name" "$helper"; do
        if [ -e "$path" ] || [ -L "$path" ]; then
            mv "$path" "$backup/"
        fi
    done
    printf 'Saved installation in %s\n' "$backup"
)
```

Record the printed backup path. From the **setup computer**, run the installer from the extracted bundle. To keep a
custom display name, pass it with `--name`. Verify AirPrint discovery, print a small PDF or photo, and check the printer
webpage. If the new installation enables scanning, scan a page. [Installation instructions](../README.md#install)

Keep the backup on the router through the replacement. The installer reuses the queue ID and UUID from the latest valid
`before-replacement-*` backup, so devices with the queue already saved can find it again. Previous print jobs stay in
the backup.

To roll back, stop the replacement and move its files aside using the same backup steps. Move the saved `rootfs`,
`mg6150-airprint.service`, and `queue-name` back under `/opt/var/lib/merlin-airprint/`, and restore `S61merlin-airprint`
to `/opt/etc/init.d/`. Restore to empty paths, then run `sh "$helper" start`.

For a failed USB stick, prepare a new ext4 Entware volume and install a verified release bundle. To reuse a saved
installation, restore its files to the paths above after setting up Entware. See the build instructions for creating a
new bundle from source. The initial plan records the original deployment and Entware
trial. [Build instructions](../README.md#build-and-publish), [Initial plan](initial-plan.md)
