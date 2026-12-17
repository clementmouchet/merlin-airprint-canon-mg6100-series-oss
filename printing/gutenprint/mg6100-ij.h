/* Measured MG6100 colour separations and grey ramps. See ../reference/README.md.
 * Compiled into Gutenprint's Canon module (GPL-2.0-or-later). */
#include "mg6100-ij-data.h"

typedef struct {
  const unsigned short *table;
  unsigned short *row;
  unsigned channels;
  int rgb, invert, sixteen, ramp;
} mg6100_ij_t;

/* Select by the effective media, mode and wire channels of this page. A
 * saved preset name alone cannot tell us which inks the printer expects. */
static void
mg6100_ij_init(stp_vars_t *v, stp_image_t *image, const canon_privdata_t *pd,
               mg6100_ij_t *ij)
{
  static const struct {
    const char *media, *mode, *inks;
    int duplex, ramp;
    const unsigned short *table;
    const char *name;
  } profiles[] = {
#define IJ_TABLE(id) mg6100_##id, #id
    { "Plain", "300x300dpi",      "K",    0, 1, IJ_TABLE(fast_gray) },
    { "Plain", "300x300dpi",      "CMYK", 0, 0, IJ_TABLE(fast) },
    { "Plain", "300x300dpi",      "CMYK", 1, 0, IJ_TABLE(fast_duplex) },
    { "Plain", "300x300dpi",      "CMYK", 1, 1, IJ_TABLE(fast_duplex_gray) },
    { "Plain", "600x600dpi",      "K",    0, 1, IJ_TABLE(plain_gray) },
    { "Plain", "600x600dpi_high", "K",    0, 1, IJ_TABLE(plain_high_gray) },
    { "Plain", "600x600dpi",      "CMYK", 0, 0, IJ_TABLE(plain) },
    { "Plain", "600x600dpi_high", "CMYK", 0, 0, IJ_TABLE(plain_high) },
    { "Plain", "600x600dpi",       "CMYK", 1, 0, IJ_TABLE(duplex) },
    { "Plain", "600x600dpi",       "CMYK", 1, 1, IJ_TABLE(duplex_gray) },
    { "Plain", "600x600dpi_high2", "CMYK", 1, 0, IJ_TABLE(duplex) },
    { "Plain", "600x600dpi_high2", "CMYK", 1, 1, IJ_TABLE(duplex_gray) },
    { "PhotopaperMatte", "600x600dpi_photohigh",     "CMYk",  0, 0, IJ_TABLE(matte) },
    { "DiscCompat",      "600x600dpi_photohigh3",    "CMYk",  0, 0, IJ_TABLE(disc) },
    { "GlossyPaper",     "600x600dpi_photoij",       "CMYkH", 0, 0, IJ_TABLE(glossy) },
    { "GlossyPaper",     "600x600dpi_photohighmono", "CMYkH", 0, 1, IJ_TABLE(glossy_gray) }
#undef IJ_TABLE
  };
  const char *input = stp_get_string_parameter(v, "InputImageType");
  const char *depth = stp_get_string_parameter(v, "ChannelBitDepth");
  const char *media = pd->pt->name;
  int duplex = pd->duplex_str && !strncmp(pd->duplex_str, "Duplex", 6);
  int dye_mono = pd->mode->flags & MODE_FLAG_DYE_MONO;
  unsigned i;
  if (strcmp(stp_get_driver(v), "bjc-PIXMA-MG6150") || !input || !depth || !pd->channel_order)
    return;
  if (!strcmp(media, "Plain") && stp_get_boolean_parameter(v, "FullBleed"))
    return;
  /* Both glossy papers produced identical ink rasters. */
  if (!strcmp(media, "PhotoPlusGloss2"))
    media = "GlossyPaper";

  ij->rgb = !strcmp(input, "RGB");
  ij->invert = !strcmp(input, "Grayscale");
  ij->sixteen = !strcmp(depth, "16");
  if ((!ij->rgb && !ij->invert && strcmp(input, "Whitescale")) ||
      (!ij->sixteen && strcmp(depth, "8")))
    return;

  ij->ramp = !ij->rgb || dye_mono;
  for (i = 0; i < sizeof(profiles) / sizeof(profiles[0]); i++)
    {
      if (duplex != profiles[i].duplex || ij->ramp != profiles[i].ramp ||
          strcmp(media, profiles[i].media) || strcmp(pd->mode->name, profiles[i].mode) ||
          strcmp(pd->channel_order, profiles[i].inks))
        continue;
      stp_dprintf(STP_DBG_CANON, v, "MG6100 IJ Match: %s\n", profiles[i].name);
      ij->table = profiles[i].table;
      /* The two-ink photo mode sends blank CMY planes outside the ditherer. */
      ij->channels = dye_mono ? 2 : pd->num_channels;
      /* Keep input separate so RGB can also be reduced to two inks. */
      ij->row = stp_malloc((ij->channels + (ij->rgb ? 3 : 1)) *
                           sizeof(*ij->row) * stp_image_width(image));
      return;
    }
}

/* Use finer spacing near black on each RGB axis. Interpolate in
 * tetrahedra so neutral inputs stay on the measured neutral diagonal.
 * All weights are nonnegative and sum to step, including the shorter
 * final interval. The weighted sum fits in 32 bits. */
static void
mg6100_separate(const mg6100_ij_t *ij, unsigned r, unsigned g, unsigned b,
                 unsigned short *out)
{
  static const unsigned knots[] =
    {0, 1, 4, 9, 16, 32, 48, 64, 80, 96, 112, 128, 144, 160, 176, 192, 208, 224, 240, 255};
  const unsigned step = 4096;
  unsigned f[3] = {r, g, b};
  unsigned stride[3] = {20 * 20, 20, 1};
  unsigned i, j, base = 0;
  const unsigned short *p0, *p1, *p2, *p3;
  unsigned n = ij->channels;

  for (i = 0; i < 3; i++)
    {
      unsigned cell = f[i] / (16 * 257);
      unsigned width;
      if (cell)
        cell += 3;
      else
        while (f[i] >= knots[cell + 1] * 257) cell++;
      width = (knots[cell + 1] - knots[cell]) * 257;
      base += cell * stride[i];
      f[i] = ((f[i] - knots[cell] * 257) * step + width / 2) / width;
    }
  for (i = 1; i < 3; i++)
    for (j = i; j && f[j] > f[j - 1]; j--)
      {
        unsigned temp = f[j];
        f[j] = f[j - 1];
        f[j - 1] = temp;
        temp = stride[j];
        stride[j] = stride[j - 1];
        stride[j - 1] = temp;
      }

  p0 = ij->table + base * n;
  p1 = p0 + stride[0] * n;
  p2 = p1 + stride[1] * n;
  p3 = p2 + stride[2] * n;
  for (i = 0; i < n; i++)
    {
      /* Move C M Y behind the black and optional grey dither channels. */
      unsigned k = (i + 3) % n;
      out[i] = ((step - f[0]) * p0[k] + (f[0] - f[1]) * p1[k] +
                (f[1] - f[2]) * p2[k] + f[2] * p3[k] + step / 2) / step;
    }
}

/* Interpolate 16-bit inputs between the 256 measured grey levels. Duplex
 * greys use CMYK. The other ramps are already in K or k H dither order. */
static void
mg6100_tone(const mg6100_ij_t *ij, unsigned tone, unsigned short *out)
{
  unsigned n = ij->channels, i, f = tone % 257;
  const unsigned short *p = ij->table + (tone / 257) * n;
  for (i = 0; i < n; i++)
    {
      unsigned k = n == 4 ? (i + 3) % n : i;
      out[i] = f ? ((257 - f) * p[k] + f * p[n + k] + 128) / 257 : p[k];
    }
}

static int
mg6100_ij_row(stp_image_t *image, int row, const mg6100_ij_t *ij, unsigned *zero_mask)
{
  unsigned width = stp_image_width(image), x, used = 0;
  unsigned samples = ij->rgb ? 3 : 1;
  unsigned short *input = ij->row + width * ij->channels;
  unsigned char *bytes = (unsigned char *) input;
  if (stp_image_get_row(image, bytes, (size_t) width * samples * (ij->sixteen ? 2 : 1), row)
      != STP_IMAGE_STATUS_OK)
    return 2;
  for (x = 0; x < width; x++)
    {
      unsigned short *out = ij->row + ij->channels * x;
      unsigned i, pixel[3];
      for (i = 0; i < samples; i++)
        {
          unsigned pos = x * samples + i;
          pixel[i] = ij->sixteen ? input[pos] : bytes[pos] * 257;
        }
      if (ij->ramp)
        {
          /* Some applications send RGB even with Black and Gray selected. */
          unsigned tone = ij->rgb
            ? (299 * pixel[0] + 587 * pixel[1] + 114 * pixel[2] + 500) / 1000
            : ij->invert ? 65535 - pixel[0] : pixel[0];
          mg6100_tone(ij, tone, out);
        }
      else
        mg6100_separate(ij, pixel[0], pixel[1], pixel[2], out);
      for (i = 0; i < ij->channels; i++)
        if (out[i]) used |= 1u << i;
    }
  *zero_mask = ((1u << ij->channels) - 1) ^ used;
  return 0;
}
