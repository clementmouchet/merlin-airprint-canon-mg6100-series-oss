# IJ Match for the MG6100

The filter uses ink amounts measured from the MG6100 Linux IJ 3.40 driver. It selects a table per page using the actual media, resolution, print mode, ink channels and duplex setting. The generic CUPS quality choices inherit the selected paper and binding. Manual combinations outside the measured modes use Gutenprint’s normal processing.

[mg6100-ij.h](../gutenprint/mg6100-ij.h) passes the [measured ink amounts](tables/) directly to Gutenprint’s dither engine. The presets bypass the generic colour conversion and its brightness, saturation and contrast controls. Building and printing require no Canon software.

## Calibration source

These tables come from the [MG6100 macOS driver project](https://github.com/clementmouchet/canon-pixma-mg6100-series-oss).
The Merlin build uses Debian’s matching Gutenprint source and XML files. Its [offline tests](../tests/test-print-settings)
check profile selection, ink coverage and disc masks. Physical output can vary with ink, paper and application colour
management. Glossy monochrome deliberately omits the three colour inks present in Canon’s reference.

## How the tables work

[measure.py](measure.py) reads the Canon raster commands and expands PackBits. For each ink it decodes the dot levels using the relative weights in Gutenprint 5.3.5’s `canon-inks.h`. It rounds the mean coverage to a value from 0 to 65535.

The colour chart uses 28 × 28 pixel patches. Each RGB axis samples 0, 1, 4, 9, the multiples of 16 through 240, and 255, with blue varying fastest. Tetrahedral interpolation keeps equal RGB inputs on the measured neutral diagonal. The 416 validation patches, 256 greys and 512 dark samples follow the grid. The disc comparison places only these extra patches in two rectangles within the printable ring. The script samples the central 22 × 22 pixels, or 10 × 10 in the scaled 300 dpi CUPS output.

Grey bands measure 512 × 12 pixels in the 600 dpi reference and 256 × 6 at 300 dpi. The script samples the middle 512 × 8 or 256 × 4 in the scaled output. The filter interpolates between adjacent levels for 16-bit input. The build tests also check that the CMY planes are blank for monochrome photos and verify both normal and printable disc hubs.

## Reproduce offline

Use Python 3 from the project root. Only regeneration requires the separately obtained [Canon Linux driver](https://sg.canon/en/support/0100302002). The measurements used [this source snapshot](https://github.com/teast/cnijfilter/tree/b347f02ae186c14f4abf5db9c1e84947156acca6) with model 376 and the 64-bit libraries in an isolated Linux x86-64 container without network or printer access. Capture the filter’s standard output without scaling the PPM. Use the default gamma and colour adjustments.

```sh
tool=printing/reference/measure.py
python3 "$tool" chart chart.ppm
python3 "$tool" chart --ramp ramp.ppm
python3 "$tool" chart --ramp --dpi 300 fast.ppm
for paper in glossypaper glossygold matte; do
    cifmg6100 --papersize 4X6 --imageres 600 --paperload asf \
        --media "$paper" --quality 2 --renderintent photo < chart.ppm > "$paper.esc"
    python3 "$tool" extract "$paper.esc" "$paper.csv"
done
cmp glossypaper.csv printing/reference/tables/mg6100-glossy.csv
cmp glossygold.csv printing/reference/tables/mg6100-glossy.csv
cmp matte.csv printing/reference/tables/mg6100-matte.csv

cifmg6100 --papersize a4 --imageres 600 --media plain --quality 3 < chart.ppm > plain.esc
python3 "$tool" extract plain.esc plain.csv
cmp plain.csv printing/reference/tables/mg6100-plain.csv
```

For plain paper, use quality 2 for High, 3 for Standard, or 4 with `--imageres 300` for Fast. Use the same colour PPM at either resolution. Add `--duplex` for two-sided printing. The two 600 dpi duplex settings produced identical measurements with distinct quality codes.

For greys, add `--grayscale`, feed `ramp.ppm` at 600 dpi or `fast.ppm` at 300 dpi, and use `extract --ramp`. For the glossy two-ink table, use the glossy paper command with `--grayscale` and retain columns 4 and 5 with `cut -d, -f4,5`.

The Linux command-line menu omits disc printing. For the disc reference only, use a separate build of the open-source front end. Immediately before `CNCL_SetParam` in `bjfilter.c`, set `CnclData.MediaType = 1031` (DISC1), `CnclData.MediaSupply = 1026` and `CnclData.PaperSize = 1086`. Run it with `--papersize a4 --imageres 600 --media matte --quality 2 --renderintent photo` to pass the full rectangular chart to the disc conversion. Confirm the output contains `ESC (c 30 0c 03`, `ESC (l 3a 12 00` and CMYk at 5/5/4/4 levels before extracting. This unmasked test stream is for measurement only. Never send it to a printer.

To render a chart through Merlin, use the PPD and filter from the built Debian image. Run the chart tool in an
environment with Python 3 and libcups. The filter runs inside the image with its matching Gutenprint XML data.

```sh
docker build --platform linux/arm64 -t merlin-print-test .
ppd=/usr/local/share/merlin-airprint/mg6150.ppd
docker run --rm --network none merlin-print-test cat "$ppd" > mg6150.ppd
python3 "$tool" raster mg6150.ppd --preset GlossyIJ |
    docker run --rm -i --network none -e PPD="$ppd" merlin-print-test \
        /usr/lib/cups/filter/rastertomg6100 1 build Chart 1 'media=w288h432 APPrinterPreset=GlossyIJ' > glossy.esc
python3 "$tool" compare glossypaper.esc glossy.esc
```

For other profiles, use the same preset name for the raster generator and filter. Omit the media override for
`CDHigh` and `CDHighHub`. Use `compare --ramp` for grayscale.
