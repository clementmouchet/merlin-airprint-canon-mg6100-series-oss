# Running the tests

Run the quick configuration and discovery checks from the repository root.

```sh
sh tests/run.sh
```

The checks use stubbed Bonjour and SSH commands to verify installer selection, manual overrides, and the configuration
staged for the router, including the default scanner setting and the `--no-scan` override. They also cover Bonjour
escaping, model defaults, local network settings, and the scanner advertisement and BJNP target for the selected printer.

For the same ARM64 integration suite used in GitHub Actions, build the installer or use a release archive with its
adjacent checksum file. Docker must be able to run `linux/arm64` containers.

```sh
mkdir -p build
sh scripts/build-bundle.sh build/test-installer
sh tests/run.sh build/test-installer/merlin-airprint-canon-mg6100-series-oss-patched.tar.gz
```

The Docker build runs [filter tests](../printing/tests/test-print-settings) on Debian’s patched Gutenprint.
They check the IJ Match tables selected by each preset, decode neutral ramps and both CD masks, and verify that
incompatible paper and tray choices fail before any Canon commands are written.

The suite checks archive checksums, the CUPS scheduler and libraries, the installed model, Bonjour metadata, IPP
preset discovery and migration from the older single-sided PPD. It captures the Canon data produced by the full
PDF and Apple Raster pipelines for duplex, draft monochrome, glossy photo and CD jobs. It uses stubbed ink reports and LPD delivery to verify CUPS
supply attributes and backend error handling in the container. The scanner check uses SANE's software test backend to
verify that AirSane serves eSCL capabilities, completes a flatbed scan and returns a PNG, and closes its listener on
shutdown. It also checks that the scanner web interface is disabled.
The suite needs no router or printer.
