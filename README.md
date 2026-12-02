# Merlin AirPrint Canon PIXMA MG6100 Series OSS

Print and scan with a Wi-Fi Canon PIXMA through an Asuswrt-Merlin router. Apple devices discover the print queue over
Bonjour, the router converts PDF, Apple Raster and JPEG with Debian CUPS and Gutenprint, and the Canon receives the
job over LPD.

```mermaid
flowchart LR
    apple["iPhone, iPad, or Mac"]

    subgraph router["Asuswrt-Merlin router"]
        avahi["Avahi<br/>Bonjour advertisement"]
        cups["Debian CUPS + Gutenprint<br/>AirPrint queue and print conversion"]
    end

    canon["Canon PIXMA<br/>Wi-Fi printer"]

    apple -. Discovers the queue over Bonjour .-> avahi
    apple -->|"PDF, Apple Raster, or JPEG over IPP"| cups
    cups -->|"Printer-ready data over LPD"| canon
```

AirSane shares the Canon’s flatbed through AirScan. Scan from Image Capture or Preview on a Mac.

The verified hardware is an ASUS RT-AX86U running AArch64 Asuswrt-Merlin 388.13_0 and a Canon PIXMA MG6150.
The installer discovers Canon MG6100-series LPD advertisements from their Bonjour metadata.
The MG6150 is the model tested for printing, all six ink levels, and a flatbed scan through macOS Image Capture.

## CUPS changes

The installer rebuilds the scheduler from the bundled version of Debian Bookworm CUPS.

- **Ink supply descriptions.** CUPS replaces the IPP `printer-supply-description` attribute with
  a correctly typed set of cartridge names after each ink report. Repeated refreshes therefore produce valid IPP
  replies without duplicate attributes. [Ink supply patch](patches/cups-supply-description.patch)
- **Shared printing.** For Debian CUPS `2.4.2-3+deb12u10`, the build applies two OpenPrinting backports that fix
  a scheduler crash and a job authorization regression when a LAN client prints without a corresponding router account.
  [Shared printing patch](patches/cups-nonlocal-printing.patch)
- **Printer webpage.** CUPS reports the URL of the Canon’s built-in webpage in IPP
  `printer-more-info`. The iPhone’s **Web Page** button and other clients that read this attribute use that URL.
  The installer also advertises the URL in Bonjour `adminurl`. [Printer webpage patch](patches/cups-printer-webpage.patch)

> The router uses the rebuilt scheduler when its build version matches the installed `cups-daemon` and `libcups2` 
> packages. A version mismatch after a package update makes the router start Debian’s packaged scheduler.
> [Checking the scheduler and package versions](docs/manual-recovery.md#the-iphone-web-page-button-opens-the-router) · 
> [Debian source versions and upstream commits](THIRD-PARTY-NOTICES.md#exact-debian-sources)

## Install

1. On the router, enable LAN-only SSH and Merlin’s custom JFFS scripts. Use amtm to install 64-bit Entware on an ext4
   USB stick. The installer uses the existing `/opt` mount. Enable Bonjour and LPR on the Canon and keep it on the main
   LAN. [Merlin Entware setup](https://github.com/Asuswrt-Merlin/asuswrt-merlin.ng/wiki/Entware#setup)
2. From the Mac or Linux setup computer, make a regular SSH connection to verify the router’s host key. Configure SSH
   key authentication before running the installer.
3. Download and extract the installer bundle
   from [GitHub Releases](https://github.com/clementmouchet/merlin-airprint-canon-mg6100-series-oss/releases/latest).
   Check the archive against its adjacent `.sha256` file. Run the installer from the extracted directory.

```sh
shasum -a 256 -c merlin-airprint-canon-mg6100-series-oss-patched.tar.gz.sha256
tar -xzf merlin-airprint-canon-mg6100-series-oss-patched.tar.gz
cd merlin-airprint-canon-mg6100-series-oss-patched
sh install-airprint.sh --router USER@ROUTER
```

On Linux, use `sha256sum -c` if `shasum` is unavailable.

The installer discovers the printer’s name, address, LPD queue, and model metadata. Bonjour advertises the Canon’s short
model and product names, with `Canon MG6100 series` as the default model. A saved AirPrint printer in macOS shows the
installed print stack versions in Printer Info. The installer reads Merlin’s main LAN settings and creates one shared
queue with the location `via` followed by the router’s hostname.
It publishes the queue’s Apple Raster capabilities and two-sided support so iOS can validate its print settings.
The queue defaults to one-sided printing.

A DHCP reservation keeps the printer’s discovered address stable. The installer verifies archive integrity and stops
before upload if it finds an existing installation.

Use `--printer` to select the Canon directly when discovery finds multiple matches or Bonjour is unavailable.
Use `--name` to set the queue’s display name.

```sh
sh install-airprint.sh --router USER@ROUTER --printer PRINTER_HOST_OR_IPV4 --name 'Office printer'
```

`--resource` overrides the advertised LPD queue. The installer enables scanning for the selected Wi-Fi Canon by
default. Use `--no-scan` for printing only. `--enable-startup` opts into amtm’s existing boot hooks.

When replacing an installation, keep its backup on the router so the installer can reuse the queue ID and UUID. Pass
`--name` to keep a custom display name. Choose a name distinct from the Canon’s own Bonjour name. For example, use
`--name 'Canon PIXMA MG6150'` if the Canon advertises
`Canon-MG6150`. [Backup and replacement steps](docs/manual-recovery.md#back-up-replace-or-roll-back)

### What's on the router

The installer uses the ext4 USB stick that holds Entware. On the router, run `readlink -f /opt` to find the
physical USB path. In the verified setup, `/opt` resolves to
`/tmp/mnt/entware/entware`. [Verified installation](docs/manual-recovery.md#verified-installation)

| Router path                                            | What it contains                                                                                                                                                                                                     |
|--------------------------------------------------------|----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| `/opt/var/lib/merlin-airprint/rootfs/`                 | The Debian chroot with CUPS, Gutenprint, SANE and AirSane. It contains the print queue, scanner settings and service logs. |
| `/opt/var/lib/merlin-airprint/queue-name`              | The CUPS queue identifier. Fresh installations use `merlin-airprint`.                                                                                                                                                |
| `/opt/var/lib/merlin-airprint/mg6150-airprint.service` | The saved Bonjour service definition.                                                                                                                                                                                |
| `/opt/etc/init.d/S61merlin-airprint`                   | The router’s service helper. With `--enable-startup`, amtm runs it through its existing boot hooks.                                                                                                                  |
| `/tmp/avahi/services/mg6150-airprint.service`          | The live Bonjour service definition used by Merlin’s Avahi. The helper creates it when publishing the queue and removes it on stop.                                                                                  |
| `/tmp/avahi/services/mg6150-airscan.service`           | The live scanner advertisement. The helper publishes it when AirSane can reach the Canon. |

## Scan

Keep the Canon powered on and connect your Mac to the router’s main LAN. With a page on the flatbed, open
**Image Capture** and look under **Shared** for your Canon with a name ending in **(AirScan)**. Select it and click
**Scan**. In **Preview**, choose **File → Import from Scanner**. [Apple’s Preview guide](https://support.apple.com/guide/preview/prvw28034/mac)

If the printer was off when the bridge started, turn it on and run
`sh /opt/etc/init.d/S61merlin-airprint start-scanner` on the router. [Scanner troubleshooting](docs/manual-recovery.md#the-scanner-does-not-appear)

## Operate and recover

The print backend queries all six estimated ink levels over Canon BJNP after the printer accepts a job over LPD.
CUPS keeps the last reading when the Canon is unavailable. On the router, use the service helper to inspect status or
schedule a zero-page ink refresh on demand.

```sh
helper=/opt/etc/init.d/S61merlin-airprint
sh "$helper" status
sh "$helper" refresh-supplies
```

> Run `sh "$helper" stop` before ejecting the USB stick and `sh "$helper" start` to resume.

These commands control printing and scanning together. To control scanning separately, use
`sh "$helper" start-scanner` or `sh "$helper" stop-scanner`.

The [manual recovery guide](docs/manual-recovery.md) covers the layout, backups, replacing an existing installation, 
and boot validation.

## Uninstall

From the extracted installer bundle, run the uninstaller on your setup computer using the same router SSH login as
for installation.

```sh
sh uninstall-airprint.sh --router USER@ROUTER
```

The uninstaller stops printing and scanning and removes their router files, including the Debian filesystem, print
queue, pending jobs, logs, and Bonjour advertisements. Add `--purge-backups` to delete the timestamped backups created
by the recovery guide too. [Uninstallation and backup details](docs/manual-recovery.md#uninstall-the-bridge)

## Build and publish

Build the installer using Docker with ARM64 support. Use a new output directory.

```sh
mkdir -p build
sh scripts/build-bundle.sh build/installer
./.github/scripts/build-site
```

Run `sh tests/run.sh` for quick discovery and configuration checks. Pass the built installer archive to also test
CUPS, Gutenprint, ink reporting, and eSCL scanner discovery in an isolated ARM64 container. [Test suite](tests/README.md)

GitHub Actions builds and tests the installer on pushes and pull requests. Pushing a `v*` tag runs the same
checks and archives the matching Debian and AirSane sources before publishing the installer, sources, and checksums to a GitHub
Release.

Set the repository’s Pages source to **GitHub Actions** in **Settings → Pages**.
The [Pages workflow](.github/workflows/pages.yml) builds the static site and publishes it from `main`. The downloads use
the repository that builds the
site. [GitHub Pages workflow setup](https://docs.github.com/en/pages/getting-started-with-github-pages/using-custom-workflows-with-github-pages)

## License

The project is [MIT licensed](LICENSE). See the [third-party notices](THIRD-PARTY-NOTICES.md) for Debian, CUPS, the
Canon status integration, and the other bundled components.
