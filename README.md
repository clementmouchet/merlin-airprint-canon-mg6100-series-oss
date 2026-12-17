# Merlin AirPrint Canon PIXMA MG6100 Series OSS

Print from an iPhone, iPad, or Mac and scan from a Mac through an Asuswrt-Merlin router connected to a Wi-Fi Canon PIXMA.
The router advertises AirPrint and AirScan over Bonjour. Debian CUPS and Gutenprint convert PDF, Apple Raster, and
JPEG jobs and send them to the Canon over LPD. AirSane exposes the Canon’s flatbed over AirScan (eSCL) using the SANE
PIXMA backend to communicate with the Canon over Wi-Fi.

```mermaid
flowchart LR
    print_client["iPhone, iPad, or Mac<br/>AirPrint"]
    scan_client["Mac<br/>Image Capture or Preview"]

    subgraph router["Asuswrt-Merlin router"]
        avahi["Avahi<br/>AirPrint and AirScan discovery"]
        cups["Debian CUPS + Gutenprint<br/>AirPrint queue and print conversion"]
        airsane["AirSane + SANE PIXMA<br/>AirScan service and scanner backend"]
    end

    canon["Wi-Fi Canon PIXMA<br/>Printer and flatbed scanner"]

    avahi -. Bonjour .-> print_client
    avahi -. Bonjour .-> scan_client
    print_client -->|"PDF, Apple Raster, or JPEG over IPP"| cups
    cups -->|"Printer-ready data over LPD"| canon
    scan_client <-->|"AirScan over eSCL/HTTP"| airsane
    airsane <-->|"Canon BJNP over Wi-Fi"| canon
```

The verified hardware is an ASUS RT-AX86U running AArch64 Asuswrt-Merlin 388.13_0 and a Canon PIXMA MG6150.
The installer discovers Canon MG6100-series LPD advertisements from their Bonjour metadata.
The MG6150 is the model tested for printing, all six ink levels, and a flatbed scan through macOS Image Capture.

## Print settings

Documents default to **A4, colour, 600 dpi and two-sided printing along the long edge**. The queue also supports
short-edge binding. The router advertises the following presets over IPP. Some print dialogs show only the individual
paper, quality, colour and two-sided controls. A saved app setting can override the queue default.

| Preset in the print dialog | Settings | CUPS ID |
| --- | --- | --- |
| Document - Color (Double-Sided) | Two-sided colour on plain paper | `DocumentColorDuplex` |
| Document - Color (Single-Sided) | Single-sided colour on plain paper | `DocumentColorSimplex` |
| Document - Grayscale (Double-Sided) | Two-sided grayscale on plain paper | `DocumentGrayDuplex` |
| Document - Grayscale (Single-Sided) | Single-sided grayscale on plain paper | `DocumentGraySimplex` |
| Document - Glossy High (IJ Match) | Single-sided colour document on Glossy Photo Paper, five inks | `DocumentGlossyIJ` |
| Document - Glossy II High (IJ Match) | Single-sided colour document on Photo Paper Plus Glossy II, five inks | `DocumentGlossy2IJ` |
| Fast Black & White | Draft, 300 dpi, single-sided plain paper, pigment black (PGBK) | `FastBlackWhite` |
| Glossy Photo - High (IJ Match) | Glossy Photo Paper, five inks including photo black and grey | `GlossyIJ` |
| Glossy II - High (IJ Match) | Photo Paper Plus Glossy II, the same five inks | `Glossy2IJ` |
| Black & White Photo - High | Glossy Photo Paper, photo black (BK) and grey (GY) only | `PhotoBlackWhite` |
| Matte Photo - High | Matte Photo Paper, four inks | `MattePhoto` |
| High Quality CD (120 mm) | 120 mm printable disc with a standard centre | `CDHigh` |
| High Quality CD (120 mm, Print to Hub) | 120 mm printable disc with a printable centre | `CDHighHub` |

For CUPS commands, use the ID with `APPrinterPreset`, for example `-o APPrinterPreset=DocumentGlossyIJ`.

**For glossy documents**, choose **Document - Glossy High (IJ Match)** or **Document - Glossy II High (IJ Match)**.
Both keep the selected sheet size and use the corresponding photo ink settings. If your app only shows individual
controls, select the glossy finish, rear tray, High quality, colour and one-sided printing.

**For photos**, load the rear tray, choose the actual paper size and finish, set quality to High and turn off
two-sided printing. For black and white on glossy paper, select monochrome. With photo media selected, the router
uses High and single-sided printing when the job omits those options. Explicitly incompatible tray or duplex settings
can cause a job to be rejected.

**For discs**, use tray G and a 120 mm inkjet-printable disc. Centre the artwork on the disc page. The driver masks
the area outside a roughly 116 mm circle and leaves a 43 mm centre unprinted. Choose Print to Hub only for a disc
coated down to the 16 mm centre. Wait for the printer’s prompt before loading the tray. If a client cannot select
the disc size and tray, use a client that supports the complete preset.

[IJ Match](printing/reference/README.md) selects measured Canon ink amounts for these presets. Single-sided grayscale
documents use PGBK alone. Two-sided grayscale uses colour inks alongside PGBK. Glossy monochrome keeps only BK and
GY. Other manual combinations can use Gutenprint’s usual colour processing. The build tests the output digitally.
Physical colour and disc alignment still depend on the printer and media.

## CUPS changes

The installer rebuilds the scheduler from the bundled version of Debian Bookworm CUPS.

- **AirPrint presets.** The scheduler publishes the document, photo and disc settings in `job-presets-supported`
  and handles media defaults before rasterisation. [Preset patch](patches/cups-airprint-presets.patch) ·
  [MG6100 filter build](printing/build-filter)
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
   Check the archive against its adjacent `.sha256` file before extracting it. For a signed check, follow
   [Verify the release signature](#verify-the-release-signature) before running the installer.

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
See [Print settings](#print-settings) for the duplex default and paper options.

A DHCP reservation keeps the printer’s discovered address stable. The installer verifies archive integrity and stops
before upload if it finds an existing installation.

Use `--printer` to select the Canon directly when discovery finds multiple matches or Bonjour is unavailable.
Use `--name` to set the queue’s display name.

```sh
sh install-airprint.sh --router USER@ROUTER --printer PRINTER_HOST_OR_IPV4 --name 'Office printer'
```

`--resource` overrides the advertised LPD queue. The installer enables scanning for the selected Wi-Fi Canon by
default. Use `--no-scan` for printing only. `--enable-startup` uses amtm’s boot hooks and sets up automatic shutdown
before the Entware USB volume is unmounted. [USB unmount hook](docs/manual-recovery.md#stop-the-bridge-before-usb-unmount)

When replacing an installation, keep its backup on the router so the installer can reuse the queue ID and UUID. Pass
`--name` to keep a custom display name. Choose a name distinct from the Canon’s own Bonjour name. For example, use
`--name 'Canon PIXMA MG6150'` if the Canon advertises
`Canon-MG6150`. [Backup and replacement steps](docs/manual-recovery.md#back-up-replace-or-roll-back)

### Verify the release signature

GitHub signs an attestation for each immutable release that identifies the tag, its commit, and the uploaded assets.
From the download folder, use a current GitHub CLI and replace `vX.Y.Z` with the tag shown on the release page.
[GitHub’s release verification guide](https://docs.github.com/en/code-security/how-tos/secure-your-supply-chain/secure-your-dependencies/verify-release-integrity)

```sh
repo=clementmouchet/merlin-airprint-canon-mg6100-series-oss
tag=vX.Y.Z
gh release verify "$tag" --repo "$repo"
gh release verify-asset "$tag" merlin-airprint-canon-mg6100-series-oss-patched.tar.gz --repo "$repo"
```

Use the same `verify-asset` command with `merlin-airprint-canon-mg6100-series-oss-debian-source.tar.gz` to check the
matching source archive.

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
| `/jffs/scripts/unmount` | With `--enable-startup`, a link to the service helper when this path is unused. It stops the bridge before Merlin unmounts its USB volume. |
| `/tmp/avahi/services/mg6150-airprint.service`          | The live Bonjour service definition used by Merlin’s Avahi. The helper creates it when publishing the queue and removes it on stop.                                                                                  |
| `/tmp/avahi/services/mg6150-airscan.service`           | The live scanner advertisement. The helper publishes it when AirSane can reach the Canon. |

## Scan

Scanning is enabled by default and uses the Mac’s built-in scanner support. Keep the Canon powered on and connect
your Mac to the router’s main LAN. With a page on the flatbed, open **Image Capture**, select the Canon whose name
ends in **(AirScan)** under **Shared**, and click **Scan**. In **Preview**, choose **File → Import from Scanner**.
[Apple’s Preview guide](https://support.apple.com/guide/preview/prvw28034/mac)

The router advertises the scanner separately from the print queue once AirSane can reach the flatbed. The bundled
SANE PIXMA backend attempts to close the Canon’s scan job if setup fails after the job has started.
[Scanner patch](patches/sane-pixma-scan-job.patch)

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

> For manual operation, run `sh "$helper" stop` before ejecting the USB stick and `sh "$helper" start` to resume.

These commands control printing and scanning together. To control scanning separately, use
`sh "$helper" start-scanner` or `sh "$helper" stop-scanner`.

The [manual recovery guide](docs/manual-recovery.md) covers the layout, backups, replacing an existing installation, 
and boot validation.

### Router logs

SSH into the router. The log files are under `/opt/var/lib/merlin-airprint/rootfs/var/log/` on the Entware drive.

| File under `var/log/` | What to look for |
| --- | --- |
| `cups/merlin-startup.log` | CUPS startup output. |
| `cups/access_log` | Incoming IPP requests, including whether a print job reached the router. |
| `cups/error_log` | CUPS, print filter, LPD, and ink-level warnings and errors. |
| `airsane.log` | AirSane startup and scanner errors. |

If setup fails, keep the installer output from the setup computer’s terminal. For commands to read the router logs and
save an installer transcript, see [Read the logs](docs/manual-recovery.md#read-the-logs).

## Uninstall

From the extracted installer bundle, run the uninstaller on your setup computer using the same router SSH login as
for installation.

```sh
sh uninstall-airprint.sh --router USER@ROUTER
```

The uninstaller stops printing and scanning and removes their router files, including the Debian filesystem, print
queue, pending jobs, logs, Bonjour advertisements, and the project’s registered unmount link. Add `--purge-backups`
to delete the timestamped backups created by the recovery guide too.
[Uninstallation and backup details](docs/manual-recovery.md#uninstall-the-bridge)

## Build and publish

Build the installer using Docker with ARM64 support. Use a new output directory.

```sh
mkdir -p build
sh scripts/build-bundle.sh build/installer
./.github/scripts/build-site
```

Run `sh tests/run.sh` for quick discovery and configuration checks. Pass the built installer archive to also test
CUPS, Gutenprint, ink reporting, and eSCL scanner discovery in an isolated ARM64 container. [Test suite](tests/README.md)

GitHub Actions builds and tests the installer on pushes and pull requests. Pushing a new `v*` tag also builds the
matching source archive including Debian Gutenprint, the print settings and measurements, AirSane and SANE. The release job checks that the tag still points to the built commit,
compares the uploaded installer, source archive, and both checksum files against the build’s SHA-256 digests while
the release is a draft, then publishes it and verifies GitHub’s signed release attestation.

For release logs, open the tagged run in GitHub Actions and select **Publish versioned installer and source companion**.
The **Publish and verify the immutable release** step shows the checks and attestation result.
[Installer workflow runs](https://github.com/clementmouchet/merlin-airprint-canon-mg6100-series-oss/actions/workflows/build-bundles.yml)

For a fork, select **Enable release immutability** in the repository’s **Settings → General → Releases** before pushing a release tag.
Publication locks the tag and all attached files. Rerun the failed publish job to finish uploading missing files to a
draft. If a draft contains an unexpected file or checksum, inspect it before retrying. Publish any correction to a
released archive under a new version tag. [GitHub’s immutable release documentation](https://docs.github.com/en/code-security/concepts/supply-chain-security/immutable-releases)

Dependabot checks GitHub Actions pins weekly. The approval workflow approves pin-only updates after the installer
build and security-check jobs pass for that commit. It also requires the site build when the update changes the Pages
workflow. Merging is manual. Other dependencies are monitored for security updates. Each build applies Bookworm
security upgrades to the Debian base and resolves the print and scan packages using the Bookworm repositories.
Zizmor checks pinned GitHub Actions for advisories it can match to a release.

A weekly build scans the packaged Debian filesystem and checks the bundled AirSane version against upstream advisories.
Find the reports in the workflow artifacts and alerts under **Security → Code scanning**. Review upstream advisories for
the source-built SANE PIXMA overlay separately. For a scanner security fix, update its source URL, SHA-256 checksum and
recorded version together in the [Dockerfile](Dockerfile), then run the ARM64 integration tests.
[Build workflow](.github/workflows/build-bundles.yml)

Set the repository’s Pages source to **GitHub Actions** in **Settings → Pages**.
The [Pages workflow](.github/workflows/pages.yml) builds the static site and publishes it from `main`. The downloads use
the repository that builds the
site. [GitHub Pages workflow setup](https://docs.github.com/en/pages/getting-started-with-github-pages/using-custom-workflows-with-github-pages)

## License

The project is [MIT licensed](LICENSE). See the [third-party notices](THIRD-PARTY-NOTICES.md) for Debian, CUPS, the
Canon status integration, and the other bundled components.
