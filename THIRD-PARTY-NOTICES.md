# License and third-party notices

The [project code and documentation](LICENSE) use the MIT License. The installer bundle contains a Debian Bookworm ARM64
filesystem. Debian packages retain their individual copyright notices and licenses.

## Bundled components

| Project                       | License and source                                                                                                                                                                                                                                                                                                                                                                                                                                                    |
|-------------------------------|-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| Debian Bookworm               | Component-specific licenses. The installed package notices are under `/usr/share/doc/PACKAGE/copyright` and common license texts are under `/usr/share/common-licenses` in the bundled filesystem. [Debian copyright policy](https://www.debian.org/doc/debian-policy/ch-docs.html#copyright-information)                                                                                                                                                             |
| OpenPrinting CUPS             | Apache License 2.0 with the upstream GPL/LGPL exception and additional file-specific notices. The build retains Debian's CUPS changes and patches the scheduler's ink supply descriptions and printer webpage URL. [Ink supply patch](patches/cups-supply-description.patch) · [Printer webpage patch](patches/cups-printer-webpage.patch) · [CUPS license](https://github.com/OpenPrinting/cups/blob/v2.4.2/LICENSE) · [Debian CUPS sources](https://sources.debian.org/src/cups/) |
| OpenPrinting cups-filters     | GPL, LGPL, BSD and MIT/Expat terms apply to different files. [Debian cups-filters sources and notices](https://sources.debian.org/src/cups-filters/) · [Upstream source](https://github.com/OpenPrinting/cups-filters)                                                                                                                                                                                                                                                |
| Gutenprint                    | The driver is primarily GPL version 2 or later, with separate notices for some components. [Debian Gutenprint sources](https://sources.debian.org/src/gutenprint/) · [Upstream project](https://gimp-print.sourceforge.io/)                                                                                                                                                                                                                                           |
| Artifex Ghostscript           | GNU Affero GPL version 3 terms apply to the bundled Ghostscript build, with separate notices for included components and fonts. [Artifex licensing overview](https://www.ghostscript.com/licensing/index.html) · [Debian Ghostscript sources](https://sources.debian.org/src/ghostscript/)                                                                                                                                                                            |
| SANE backends                 | GNU GPL version 2 or later, with a linking exception and file-specific notices. Debian supplies the SANE loader and `scanimage`. The installer builds the PIXMA backend from SANE 1.4.0 with the sibling driver’s scan-job patch and includes its licence, source, and patch under `/usr/local/share/doc/sane-pixma/`. [Debian SANE sources and notices](https://sources.debian.org/src/sane-backends/) · [SANE 1.4.0](https://gitlab.com/sane-project/backends/-/tags/1.4.0) · [PIXMA scan-job patch](patches/sane-pixma-scan-job.patch) |
| AirSane                       | GNU GPL version 3 or later. The bundled server is built from v0.4.16 with Debian libraries. The licence and exact upstream source are under `/usr/local/share/doc/airsane/` in the bundled filesystem. [AirSane v0.4.16](https://github.com/SimulPiscator/AirSane/releases/tag/v0.4.16) |
| Perl                          | Perl is distributed under the Artistic License or the GNU GPL, with module-specific notices. The ink filter uses Debian's `perl-base`. [Perl licensing](https://www.perl.org/about.html) · [Debian Perl sources](https://sources.debian.org/src/perl/)                                                                                                                                                                                                                |
| Canon PIXMA MG6100 Series OSS | The ink-status query is adapted from that project’s MIT-licensed `printing/ink-levels.c`. The filter retains its copyright and license notice. [Source and MIT license](https://github.com/clementmouchet/canon-pixma-mg6100-series-oss)                                                                                                                                                                                                                              |

## Exact bundled sources

Each installer includes `debian-packages.tsv` with the binary package, binary version, source package, and source
version. Version-tag releases include `merlin-airprint-canon-mg6100-series-oss-debian-source.tar.gz` with the matching
Debian source sets, the exact AirSane and SANE release archives, and the applied CUPS and PIXMA patches. Use the package
and version from the manifest to locate an individual Debian source package. For versions in the configured Debian source indexes,
`apt-get source PACKAGE=VERSION` downloads the Debian source. [Debian Snapshot archive](https://snapshot.debian.org/)

For Bookworm CUPS `2.4.2-3+deb12u10`, the build also applies OpenPrinting’s two follow-up fixes for shared printing.
The bundle includes the patches and the build recipe for the Debian source version listed for
`cups-daemon`. [Scheduler crash fix](https://github.com/OpenPrinting/cups/commit/6d97ee39fedf12a7a5429a74f4156ef9bb67f562) · [Shared printing fix](https://github.com/OpenPrinting/cups/commit/849fba7d7a1144e48d45c5e6ba2504765912ece0)

Keep the package manifest, notices, matching source access, and any patch files together when redistributing an
installer bundle.

## Router prerequisites

Asuswrt-Merlin, amtm, Entware, and the firmware’s Avahi daemon are supplied by the router or installed separately. Their
source and notices are maintained by the respective
projects. [Asuswrt-Merlin](https://github.com/RMerl/asuswrt-merlin.ng) · [amtm](https://diversion.ch/amtm.html) · [Entware](https://github.com/Entware/Entware) · [Avahi](https://github.com/avahi/avahi)
