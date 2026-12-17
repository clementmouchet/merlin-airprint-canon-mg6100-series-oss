// Generate a neutral ramp through the staged PPD or check the resulting
// Canon stream for five-ink shadows, BK/GY-only photos and disc masks.
#include <cups/ppd.h>
#include <err.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static const unsigned char tones[] = {0, 80, 128, 180, 230, 255};

// The test must exercise the staged PPD without consulting any installed queue.
static void raster(const char *options, int sixteen) {
    cups_option_t *opts = NULL;
    int count = cupsParseOptions(options, 0, &opts);
    ppd_file_t *ppd = ppdOpenFile(getenv("PPD"));
    if (!ppd) errx(1, "Cannot open staged PPD");
    ppdMarkDefaults(ppd);
    cupsMarkOptions(ppd, count, opts);
    cups_page_header2_t page;
    if (cupsRasterInterpretPPD(&page, ppd, count, opts, NULL) ||
        (page.cupsColorSpace != CUPS_CSPACE_RGB && page.cupsColorSpace != CUPS_CSPACE_W) ||
        (page.cupsHeight != 3600 && page.cupsHeight != 1800 && page.cupsHeight != 2742))
        errx(1, "Expected a 300 or 600 dpi RGB or grayscale raster on 4x6 paper or a 5-inch disc");
    ppdClose(ppd);
    cupsFreeOptions(count, opts);
    if (sixteen) {
        page.cupsBitsPerColor = 16;
        page.cupsBitsPerPixel = 16 * page.cupsNumColors;
        page.cupsBytesPerLine = page.cupsWidth * page.cupsBitsPerPixel / 8;
    }

    cups_raster_t *out = cupsRasterOpen(STDOUT_FILENO, CUPS_RASTER_WRITE_COMPRESSED);
    unsigned char *row = malloc(page.cupsBytesPerLine);
    if (!out || !row || !cupsRasterWriteHeader2(out, &page)) errx(1, "Cannot start raster");
    for (unsigned y = 0; y < page.cupsHeight; y++) {
        memset(row, tones[y * sizeof(tones) / page.cupsHeight], page.cupsBytesPerLine);
        if (cupsRasterWritePixels(out, row, page.cupsBytesPerLine) != page.cupsBytesPerLine)
            errx(1, "Cannot write raster");
    }
    free(row);
    cupsRasterClose(out);
}

// A CD5Inch raster starts 91 dots to the left of the 2741-dot square.
// Record the innermost and outermost ink across all four channels.
static int min_r2 = 3000 * 3000, max_r2;

// Each ESC (F block holds 16 PackBits rows for one ink, terminated by 0x80.
static int has_ink(const unsigned char *data, unsigned size, unsigned grey_levels, int y, int dots) {
    int x = 0;
    unsigned rows = 0, ink = 0;
    for (unsigned i = 0; i < size;) {
        unsigned code = data[i++];
        if (code == 128) {
            rows++;
            x = 0;
            y++;
            continue;
        }
        unsigned bytes = code < 128 ? code + 1 : 1;
        if (bytes > size - i) errx(1, "Truncated PackBits run");
        while (bytes--) {
            unsigned value = data[i++];
            if (grey_levels && ((value >> 4) >= grey_levels || (value & 15) >= grey_levels))
                errx(1, "Invalid grey dot code for %u levels", grey_levels);
            ink |= value;
            if (dots) {
                if (dots == 2 && ((value >> 4) >= 5 || (value & 15) >= 5))
                    errx(1, "Invalid cyan or magenta CD dot code");
                int stop = x + dots * (code < 128 ? 1 : 257 - code);
                if (stop > 3000) errx(1, "Oversized CD row");
                for (; x < stop; x += dots) {
                    if (!value) continue;
                    int dx = x - 1460, dy = y - 1370;
                    int r2 = dx * dx + dy * dy;
                    if (r2 < min_r2) min_r2 = r2;
                    if (r2 > max_r2) max_r2 = r2;
                }
            }
        }
    }
    if (rows != 16) errx(1, "Unexpected photo block height");
    return ink != 0;
}

int main(int argc, char **argv) {
    // Gutenprint rounds the 43 and 16 mm hubs to 60 and 22 pt radii.
    int disc = argc == 2 && !strcmp(argv[1], "--disc") ? 500 :
               argc == 2 && !strcmp(argv[1], "--hub") ? 183 : 0;
    int mono = argc == 2 && !strcmp(argv[1], "--mono");
    if (argc == 3 && !strcmp(argv[1], "--raster")) {
        raster(argv[2], 0);
        return 0;
    }
    if (argc == 3 && !strcmp(argv[1], "--raster16")) {
        raster(argv[2], 1);
        return 0;
    }
    if (!disc && !mono && !(argc == 2 && !strcmp(argv[1], "--glossy")))
        errx(1, "Expected --raster[16] options or --glossy, --mono, --disc, --hub");
    const char *order = disc ? "CMYk" : "CMYkH";
    int byte, used_black = 0, used_grey = 0;
    unsigned channels = 0, block = 0, grey_levels = 0, patch = 0;
    unsigned char data[65536], header[3];
    while ((byte = getchar()) != EOF) {
        if (byte != 27 || getchar() != '(') continue;
        if (fread(header, 1, 3, stdin) != 3) errx(1, "Missing Canon command length");
        unsigned size = header[1] + 256 * header[2];
        if (fread(data, 1, size, stdin) != size) errx(1, "Short Canon command");
        if (!disc && header[0] == 't') {
            // Three prefix bytes, then one three-byte descriptor per ink. H is slot 9.
            if (size != 93 || data[30] != 4 || data[32] != 8)
                errx(1, "Expected four-bit grey with eight levels");
            grey_levels = data[32];
        }
        if (header[0] == 'L' && size == strlen(order) && !memcmp(data, order, size))
            channels = size;
        if (header[0] != 'F') continue;
        if (!channels || (!disc && !grey_levels)) errx(1, "Expected %s raster", order);
        unsigned band = block / channels;
        char ink = order[block++ % channels];
        int dots = disc ? (ink == 'C' || ink == 'M' ? 2 : 4) : 0;
        int present = has_ink(data, size, ink == 'H' ? grey_levels : 0, band * 16, dots);
        if (disc) continue;
        if (mono && present) {
            if (ink == 'k') used_black = 1;
            else if (ink == 'H') used_grey = 1;
            else errx(1, "Unexpected %c ink in monochrome band %u", ink, band);
        }
        // Sample one 16-row band at the centre of each patch on the 3400-row output.
        if (patch >= sizeof(tones) || band != (2 * patch + 1) * 1700 / sizeof(tones) / 16) continue;
        unsigned tone = tones[patch];
        if (!(block % channels)) patch++;
        // The measured separation drops photo black by RGB 80 and keeps
        // grey through RGB 230. In mono all three colour planes stay blank.
        int expected = ink == 'k' ? tone == 0 : tone < 255 && (ink == 'H' || !mono);
        if (present != expected) errx(1, "Unexpected %c ink coverage at neutral %u", ink, tone);
    }
    // Allow under 1 mm for point rounding, packing and halftoning.
    if (disc && (fabs(sqrt(min_r2) - disc) > 20 || fabs(sqrt(max_r2) - 1370) > 20))
        errx(1, "Wrong disc mask at 600 dpi (radii %.1f - %.1f)", sqrt(min_r2), sqrt(max_r2));
    if (!block || block % channels || (!disc && patch != sizeof(tones)))
        errx(1, "Incomplete photo raster");
    if (mono && (!used_black || !used_grey)) errx(1, "Expected both dye black and grey ink");
    return 0;
}
