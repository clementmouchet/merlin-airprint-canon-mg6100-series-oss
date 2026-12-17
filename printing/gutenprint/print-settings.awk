/^\*(CustomStp|ParamCustomStp|cupsLanguages:)/ { next }
/^\*NickName:/ { sub(/ Simplified"$/, "\"") }
/^\*cupsFilter:/ { sub(/rastertogutenprint[.]5[.]3"/, "rastertomg6100\"") }

# Replace Gutenprint's synthetic resolution names with the two real raster
# sizes. The filter chooses a Canon mode per page using media and quality.
function conflict(a, b) {
    print "*UIConstraints: " a " " b
    print "*UIConstraints: " b " " a
}

function general(id, label, color, quality,    mode, level) {
    mode = color == "RGB" ? "color" : "monochrome"
    level = quality == "High" ? "high" : (quality == "Draft" ? "low" : "mid")
    print "*APPrinterPreset " id "/" label ": \"*ColorModel " color " *cupsPrintQuality " quality \
          " com.apple.print.preset.graphicsType General com.apple.print.preset.quality " level \
          " com.apple.print.preset.output-mode " mode "\""
}

function document(id, label, color, duplex,    gray) {
    gray = color == "Gray"
    print "*APPrinterPreset " id "/Document - " label ": \"*ColorModel " color " *MediaType Plain *InputSlot AutoSwitch"
    print "*Duplex " duplex " *cupsPrintQuality Normal *Resolution 600dpi *StpFullBleed False *StpImageType TextGraphics"
    # Two-sided grayscale uses the measured CMYK ramp. Single-sided uses PGBK alone.
    print "*StpInkType " (gray && duplex == "None" ? "Gray" : "CMYK")
    print "com.apple.print.preset.graphicsType General com.apple.print.preset.quality mid com.apple.print.preset.output-mode " (gray ? "monochrome" : "color") "\""
    print "*End"
}

function photo(id, label, paper, mono, forDocument,    slot) {
    slot = paper ~ /^DiscCompat/ ? "CD" : "Rear"
    print "*APPrinterPreset " id "/" label ": \"*ColorModel " (mono ? "Gray" : "RGB") " *InputSlot " slot " *MediaType " paper " *Duplex None"
    if (slot == "CD")
        print "*PageSize CD5Inch *StpCDInnerRadius " (paper == "DiscCompatHub" ? "Small" : "None") " *StpFullBleed False *StpiShrinkOutput Shrink"
    else if (forDocument)
        print "*StpFullBleed False *StpiShrinkOutput Shrink"
    # Both glossy modes need the colour protocol. The filter blanks CMY for BK + GY.
    print "*cupsPrintQuality High *Resolution 600dpi *StpInkType CMYK *StpImageType Photo"
    if (paper == "GlossyPaper" || paper == "PhotoPlusGloss2")
        print "*MGGlossyInk " (mono ? "Mono" : "IJ")
    print "*StpColorCorrection Accurate *StpSaturation None *StpBrightness None *StpContrast None"
    # macOS filters the preset list by graphics type. Keep photo rendering
    # for glossy documents, even when the app only lists General presets.
    print "com.apple.print.preset.graphicsType " (forDocument ? "General" : "Photo") \
          " com.apple.print.preset.quality high com.apple.print.preset.output-mode " (mono ? "monochrome" : "color") "\""
    print "*End"
}

# Give CUPS its standard photographic-matte IPP keyword while keeping
# Gutenprint's media name in the raster header.
/^\*MediaType PhotopaperMatte\// { sub(/ PhotopaperMatte\//, " Matte/") }
# Preserve the hub choice in media-col for clients without PPD options.
/^\*MediaType DiscCompat\// {
    print "*MediaType DiscCompatHub/Printable Disc (Print to Hub): \"<</MediaType(DiscCompat)/cupsInteger8 1>>setpagedevice\""
    media[++count] = "DiscCompatHub"
}
/^\*MediaType / {
    split($2, choice, "/")
    media[++count] = choice[1]
}

# Keep Gutenprint's factory default alongside the editable queue default.
/^\*(Stp)?Default(PageSize|PageRegion|ImageableArea|PaperDimension): / { $2 = "A4" }
/^\*(Stp)?DefaultDuplex: / { $2 = "DuplexNoTumble" }

/^\*ColorKeyWords: "Quality"$/ { replacing = 1 }
/^\*CloseUI: \*Resolution$/ && replacing {
    replacing = 0
    replaced++
    print "*% Begin MG6100 print settings"
    print "*OpenUI *cupsPrintQuality/Print Quality: PickOne"
    # A stale 300 dpi setting must not downsample a High job before filtering.
    print "*OrderDependency: 20 AnySetup *cupsPrintQuality"
    print "*DefaultcupsPrintQuality: Normal"
    print "*cupsPrintQuality Draft/Fast (plain paper): \"<</HWResolution[300 300]/cupsRowFeed 4>>setpagedevice\""
    print "*cupsPrintQuality Normal/Standard: \"<</cupsRowFeed 4>>setpagedevice\""
    print "*cupsPrintQuality High/High: \"<</HWResolution[600 600]/cupsRowFeed 5>>setpagedevice\""
    print "*CloseUI: *cupsPrintQuality"
    print "*OpenUI *Resolution/Resolution: PickOne"
    print "*OrderDependency: 10 AnySetup *Resolution"
    print "*DefaultResolution: 600dpi"
    print "*Resolution 600dpi/600 dpi: \"<</HWResolution[600 600]>>setpagedevice\""
    print "*Resolution 300dpi/300 dpi (plain paper): \"<</HWResolution[300 300]>>setpagedevice\""
    print "*CloseUI: *Resolution"
    print "*OpenUI *MGGlossyInk/Glossy Photo Inks: PickOne"
    print "*OrderDependency: 10 AnySetup *MGGlossyInk"
    print "*DefaultMGGlossyInk: IJ"
    print "*MGGlossyInk IJ/Color (5 inks): \"<</cupsInteger9 5>>setpagedevice\""
    print "*MGGlossyInk Mono/Black and Gray (BK + GY): \"<</cupsInteger9 2>>setpagedevice\""
    print "*CloseUI: *MGGlossyInk"

    conflict("*Resolution 300dpi", "*cupsPrintQuality High")
    for (i = 1; i <= count; i++) {
        paper = "*MediaType " media[i]
        disc = media[i] ~ /^Disc/
        if (!disc) conflict(paper, "*InputSlot CD")
        if (media[i] == "Plain") continue
        conflict(paper, "*Resolution 300dpi")
        conflict(paper, "*cupsPrintQuality Draft")
        # Only plain paper and the two plain postcard modes support duplex.
        if (media[i] != "Hagaki" && media[i] != "HagakiA") {
            conflict(paper, "*Duplex DuplexNoTumble")
            conflict(paper, "*Duplex DuplexTumble")
        }
        if (disc) {
            conflict(paper, "*InputSlot AutoSwitch")
            conflict(paper, "*InputSlot Rear")
            conflict(paper, "*StpFullBleed True")
        } else if (media[i] !~ /^(Photo|GlossyPaper|Matte|Coated|FineArt|CanonPhoto)/) continue
        conflict(paper, "*InputSlot Cassette")
        conflict(paper, "*InputSlot Continuous")
    }

    # CUPS uses the first matching color/quality preset for generic IPP jobs.
    # Keep those independent of paper type, tray and two-sided settings.
    general("DraftColor", "Draft Color", "RGB", "Draft")
    general("DraftGrayscale", "Draft Grayscale", "Gray", "Draft")
    general("Color", "Color", "RGB", "Normal")
    general("Grayscale", "Grayscale", "Gray", "Normal")
    general("HighColor", "High Quality Color", "RGB", "High")
    general("HighGrayscale", "High Quality Grayscale", "Gray", "High")

    document("DocumentColorDuplex", "Color (Double-Sided)", "RGB", "DuplexNoTumble")
    document("DocumentColorSimplex", "Color (Single-Sided)", "RGB", "None")
    document("DocumentGrayDuplex", "Grayscale (Double-Sided)", "Gray", "DuplexNoTumble")
    document("DocumentGraySimplex", "Grayscale (Single-Sided)", "Gray", "None")
    photo("DocumentGlossyIJ", "Document - Glossy High (IJ Match)", "GlossyPaper", 0, 1)
    photo("DocumentGlossy2IJ", "Document - Glossy II High (IJ Match)", "PhotoPlusGloss2", 0, 1)

    # Draft quality at 300 dpi selects Canon's fast plain-paper mode.
    # Keep grey shades in diagrams and use only the pigment black channel.
    print "*APPrinterPreset FastBlackWhite/Fast Black & White: \"*ColorModel Gray *MediaType Plain *InputSlot AutoSwitch *Duplex None"
    print "*cupsPrintQuality Draft *Resolution 300dpi *StpInkType Gray *StpImageType TextGraphics *StpColorCorrection None"
    print "com.apple.print.preset.graphicsType General com.apple.print.preset.quality low com.apple.print.preset.output-mode monochrome\""
    print "*End"

    photo("GlossyIJ", "Glossy Photo - High (IJ Match)", "GlossyPaper")
    photo("Glossy2IJ", "Glossy II - High (IJ Match)", "PhotoPlusGloss2")
    photo("PhotoBlackWhite", "Black & White Photo - High", "GlossyPaper", 1)
    photo("MattePhoto", "Matte Photo - High", "Matte")
    photo("CDHigh", "High Quality CD (120 mm)", "DiscCompat")
    photo("CDHighHub", "High Quality CD (120 mm, Print to Hub)", "DiscCompatHub")
    print "*% End MG6100 print settings"
    next
}

!replacing { print }
END {
    if (replaced != 1 || !count) {
        print "Missing Gutenprint media, quality or resolution choices" > "/dev/stderr"
        exit 1
    }
}
