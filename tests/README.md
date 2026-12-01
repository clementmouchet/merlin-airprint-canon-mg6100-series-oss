# Running the tests

Run the quick configuration and discovery checks from the repository root.

```sh
sh tests/run.sh
```

The checks use stubbed Bonjour and SSH commands to verify installer selection, manual overrides, and the configuration
staged for the router. They also cover Bonjour escaping, model defaults, and local network settings.

For the same ARM64 integration suite used in GitHub Actions, build the installer or use a release archive with its
adjacent checksum file. Docker must be able to run `linux/arm64` containers.

```sh
mkdir -p .build
sh scripts/build-bundle.sh .build/test-installer
sh tests/run.sh .build/test-installer/merlin-airprint-canon-mg6100-series-oss-patched.tar.gz
```

The suite checks archive checksums, the CUPS scheduler and libraries, the installed model, Bonjour metadata, IPP
submission, and offline rendering through Gutenprint. It uses stubbed ink reports and LPD delivery to verify CUPS
supply attributes and backend error handling in the container. It needs no router or printer.
