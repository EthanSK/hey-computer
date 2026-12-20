#!/usr/bin/env python3
"""Draw the Hey Mac website typeface from the app icon and original outlines.

Run bash docs/type/prepare.sh from the repo root to build the font and site
with the same dependency and checks used on GitHub.
— GPT-6.3 Astra
"""

from pathlib import Path
from xml.etree import ElementTree
import argparse
import io
import plistlib

import fontTools
from fontTools.feaLib.builder import addOpenTypeFeaturesFromString
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.boundsPen import BoundsPen
from fontTools.pens.recordingPen import RecordingPen
from fontTools.pens.t2CharStringPen import T2CharStringPen
from fontTools.pens.transformPen import TransformPen
from fontTools.svgLib.path import parse_path

# Ethan's "chef's knife" is the stroke that thins into the lower tip of the H.
# The cap sits at 0, the x-height at 164 and the baseline at 700, in SVG coordinates.
# Ink dimensions and side bearings are independent. Paths run clockwise with
# counter-clockwise cutouts, rounded shoulders and a square edge at the blade.
# Keep the family name aligned with the app. — GPT-6.3 Astra
with Path("Info.plist").open("rb") as info:
    PRODUCT = plistlib.load(info)["CFBundleDisplayName"]
NAME = PRODUCT + " Display"
PS_NAME = NAME.replace(" ", "") + "-Black"


# Reuse the actual H, including both round cuts and the long descender. — GPT-6.3 Astra
def icon_h():
    mark = ElementTree.parse("Resources/AppIcon.svg").find(".//*[@id='h-mark']")
    if mark is None:
        raise ValueError("Missing app icon h-mark")
    return mark.attrib["d"]


def round_bowl(x, y, w, h, reverse=False):
    """Leave a flat where the blade curves away. — GPT-6.3 Astra"""
    a, b = w * .178, h * .178
    coords = ((w * .5, 0), (w - a, 0), (w, b), (w, h * .5),
              (w, h - b), (w - a, h), (w * .5, h),
              (a, h), (0, h - b), (0, h * .5),
              (0, b), (a, 0), (w * .5, 0))

    def at(point):
        i, j = point
        return f"{x + (w - i if reverse else i):g} {y + j:g}"

    segments = ["C" + " ".join(map(at, coords[i:i + 3])) for i in range(1, 13, 3)]
    return "M" + at(coords[0]) + "".join(segments) + "Z"


def cutout(x, y, w, h):
    return round_bowl(x, y, w, h, True)


def outlines():
    # Advance width, left inset, silhouette. Only j overhangs beneath its neighbour. — GPT-6.3 Astra
    return {
        " ": (232, 0, ""),
        "H": (776, 37, icon_h()),
        "o": (590, 20, round_bowl(0, 154, 550, 556) + cutout(182, 302, 186, 260)),
        "c": (546, 20, "M507 375C383 375 367 304 276 304C214 304 181 350 181 431C181 516 216 560 285 560C372 560 409 495 503 493V651C450 689 366 710 275 710C101 710 0 598 0 431C0 266 110 154 281 154C424 154 496 245 507 375Z"),
        "e": (564, 20, "M178 483C190 543 236 575 314 575C404 575 450 542 506 516V650C445 690 368 710 276 710C108 710 0 605 0 432C0 258 109 154 271 154C436 154 524 261 524 419V453C524 470 512 483 494 483Z M176 381H351C347 316 320 283 266 283C214 283 185 319 176 381Z"),
        "a": (573, 15, "M42 222C103 179 189 154 289 154C451 154 528 231 528 379V700H451C399 700 371 675 361 639C327 687 273 711 194 711C73 711 0 645 0 539C0 423 92 374 214 361L349 346C342 306 307 288 245 288C149 288 111 335 42 341Z M352 458L254 470C205 476 180 496 180 532C180 565 205 585 247 585C308 585 352 551 352 489Z"),
        "n": (606, 35, "M0 164H72C124 164 156 193 168 237C205 185 259 154 344 154C466 154 536 235 536 369V700H460C398 700 354 655 354 585V403C354 342 327 311 275 311C219 311 182 348 182 411V700H0Z"),
        "h": (606, 35, "M0 133C0 44 63 5 182 -10V221C218 178 276 154 344 154C466 154 536 235 536 369V700H460C398 700 354 655 354 585V403C354 342 327 311 275 311C219 311 182 348 182 411V700H0Z"),
        "m": (870, 35, "M0 164H72C127 164 159 197 168 236C202 186 251 154 330 154C398 154 445 183 478 235C517 182 568 154 637 154C760 154 800 244 800 362V700H728C660 700 619 656 619 586V389C619 336 596 310 555 310C514 310 490 344 490 393V700H310V389C310 334 287 310 247 310C205 310 181 344 181 395V700H0Z"),
        "u": (606, 35, "M0 164H75C146 164 182 210 182 279V461C182 522 211 553 261 553C318 553 354 516 354 453V164H536V700H468C410 700 378 673 369 626C327 685 267 710 193 710C68 710 0 629 0 495Z"),
        "r": (425, 35, "M0 164H71C132 164 160 199 171 266C212 188 276 147 374 159V240C374 311 326 347 267 354C212 362 184 403 184 470V700H0Z"),
        "i": (260, 36, "M3 237H186V583C186 677 110 706 3 716Z" + round_bowl(0, -14, 189, 187)),
        "l": (256, 37, "M0 114C0 31 68 1 182 -10V573C182 657 124 700 0 716Z"),
        "t": (419, 8, "M71 181C71 75 127 31 253 15V164H388V206C388 278 341 306 253 306V471C253 527 277 547 325 547C351 547 379 542 389 538V681C354 700 305 709 252 709C126 709 71 642 71 510V306H0V181Z"),
        "f": (417, 9, "M69 700V311H0V173H69V160C69 37 146 -25 276 -25C323 -25 356 -20 393 -8V119C374 114 345 111 322 111C275 111 250 132 250 172H392V217C392 282 340 311 250 311V700Z"),
        "j": (275, -46, "M102 237H286V676C286 847 197 903 0 899V752C81 753 102 727 102 674Z" + round_bowl(99, -14, 189, 187)),
        "b": (615, 35, "M0 125C0 36 64 5 182 -10V218C221 175 271 154 335 154C473 154 560 266 560 427C560 602 473 710 331 710C258 710 209 685 171 640C150 692 114 700 67 700H0Z" + cutout(176, 305, 199, 254)),
        "p": (615, 35, "M0 164H72C122 164 154 187 171 227C209 179 258 154 331 154C473 154 560 262 560 437C560 598 473 710 335 710C271 710 221 689 182 646V755C182 849 109 889 0 899Z" + cutout(176, 305, 199, 254)),
        "d": (615, 20, "M560 -10V700H490C435 700 401 678 389 640C351 685 302 710 229 710C87 710 0 602 0 427C0 266 87 154 225 154C289 154 339 175 378 218V130C378 41 443 5 560 -10Z" + cutout(185, 305, 199, 254)),
        "q": (615, 20, "M560 164V899C449 886 378 849 378 755V646C339 689 289 710 225 710C87 710 0 598 0 437C0 262 87 154 229 154C302 154 351 179 389 227C405 187 438 164 489 164Z" + cutout(185, 305, 199, 254)),
        "g": (615, 20, "M560 164V644C560 818 451 902 261 902C170 902 94 878 42 844V691C134 737 180 750 266 750C340 750 378 711 378 652V624C342 660 287 679 227 679C90 679 0 576 0 416C0 257 91 154 229 154C300 154 350 176 390 222C405 184 437 164 489 164Z" + cutout(185, 301, 199, 234)),
        "v": (580, 3, "M0 164H94C167 164 197 192 215 256L293 546L397 164H574L425 633C410 681 379 700 330 700H181Z"),
        "w": (827, 2, "M0 164H80C143 164 181 194 193 256L242 510L328 187H496L581 510L648 164H823L705 627C691 678 668 700 614 700H508L409 373L321 700H139Z"),
        "y": (580, 2, "M0 164H94C164 164 196 194 216 257L300 523L392 164H576L412 682C374 810 306 897 105 902V758C171 750 207 727 226 685Z"),
        "x": (585, 3, "M0 164H135C176 164 206 181 228 218L294 326L388 164H575L406 419L579 700H455C408 700 378 682 355 644L286 531L189 700H0L176 428Z"),
        "k": (598, 35, "M0 124C0 44 57 1 182 -10V378L329 164H541L347 406L557 700H440C386 700 343 683 313 636L228 508L182 559V700H0Z"),
        "z": (512, 19, "M9 164H474V233C474 271 459 300 428 333L226 565H474V700H0V629C0 590 15 564 43 532L249 299H9Z"),
        "s": (514, 15, "M458 347C409 343 357 284 248 284C202 284 179 296 179 319C179 382 484 332 484 531C484 647 387 710 235 710C143 710 62 685 9 651V511C74 521 119 580 234 580C287 580 310 566 310 544C310 481 4 529 4 328C4 223 99 154 240 154C341 154 424 183 458 224Z"),
        # Capitals — GPT-6.3 Astra
        "A": (733, 4, "M0 700L212 85C232 29 267 0 334 0H476L725 700H512L475 576H244L207 700Z M285 427H434L360 170Z"),
        "B": (690, 44, "M0 0H328C500 0 596 61 596 182C596 263 556 311 482 338C570 359 620 415 620 502C620 636 515 700 337 700H0Z M196 275H297C363 275 395 254 395 205C395 163 365 141 304 141H196Z M196 559H313C381 559 413 538 413 490C413 440 376 417 308 417H196Z"),
        "C": (663, 24, "M611 278C475 275 457 160 348 160C256 160 204 226 204 352C204 479 259 543 360 543C475 543 500 439 610 424V635C545 687 458 712 351 712C138 712 0 576 0 352C0 134 140 -12 353 -12C513 -12 606 111 611 278Z"),
        "D": (740, 44, "M0 0H287C524 0 672 123 672 347C672 564 537 700 290 700H0Z M204 537H279C403 537 462 479 462 350C462 220 400 163 279 163H204Z"),
        "E": (615, 44, "M0 0H540V158H201V275H506V422H201V542H548V700H0Z"),
        "F": (602, 44, "M0 0H546V162H204V295H506V454H204V531C204 644 127 701 0 713Z"),
        "G": (749, 24, "M656 253C552 248 513 154 368 154C263 154 205 229 205 355C205 488 270 552 379 552C427 552 468 542 488 525V441H345V304H688V614C610 673 491 712 361 712C139 712 0 586 0 355C0 136 141 -12 364 -12C535 -12 640 83 656 253Z"),
        "I": (294, 45, "M0 0H204V538C204 644 126 702 0 713Z"),
        "J": (552, 6, "M294 0H504V426C504 619 405 712 202 712C124 712 49 694 0 664V491C52 520 105 540 162 540C252 540 294 501 294 412Z"),
        "K": (722, 44, "M0 0H203V293L429 0H670L409 312L675 700H526C467 700 422 677 389 621L271 437L203 513V700H0Z"),
        "L": (578, 44, "M0 0H204V530H528V700H0Z"),
        "M": (895, 44, "M0 700V0H175C229 0 256 25 276 76L408 436L561 0H807V700H616V303L476 700H327L188 302V700Z"),
        "N": (744, 44, "M0 700V0H114C180 0 205 16 243 77L461 416V0H656V700H476C448 700 430 682 410 651L195 306V700Z"),
        "O": (759, 24, round_bowl(0, -12, 711, 724) + cutout(207, 158, 297, 384)),
        "P": (680, 44, "M0 0H341C516 0 620 96 620 244C620 398 513 499 338 499H204V535C204 646 124 701 0 713Z M204 342H302C376 342 414 311 414 249C414 191 379 158 304 158H204Z"),
        "Q": (783, 24, "M356 -12C572 -12 712 129 712 349C712 446 689 525 639 584L736 692L585 807L486 689C447 705 404 712 356 712C129 712 0 575 0 349C0 129 138 -12 356 -12Z" + cutout(207, 158, 297, 384)),
        "R": (704, 44, "M0 0H341C515 0 618 88 618 237C618 331 571 404 484 440L650 700H507C445 700 405 674 377 621L301 474H204V700H0Z M204 325H303C375 325 412 297 412 240C412 184 379 155 304 155H204Z"),
        "S": (653, 22, "M573 243C477 238 457 142 299 142C236 142 204 158 204 194C204 287 609 222 609 477C609 631 477 712 292 712C174 712 67 676 0 630V453C79 460 155 557 299 557C368 557 401 537 401 501C401 407 5 473 5 217C5 67 131 -12 307 -12C452 -12 554 65 573 243Z"),
        "T": (643, 6, "M0 0H631V170H418V536C418 636 359 697 213 714V170H0Z"),
        "U": (729, 37, "M0 0H204V386C204 496 244 542 327 542C413 542 451 491 451 386V0H655V398C655 603 533 712 327 712C116 712 0 604 0 398Z"),
        "V": (714, 0, "M0 0H105C169 0 207 32 226 98L361 508L510 0H714L497 612C475 676 439 700 387 700H233Z"),
        "W": (1004, 0, "M0 0H96C170 0 203 27 218 95L294 468L408 24H599L712 469L808 0H1004L839 614C824 671 795 700 742 700H611L502 286L396 700H190Z"),
        "X": (718, 4, "M0 0H142C199 0 229 15 253 57L358 239L497 0H707L478 341L710 700H556C501 700 476 675 453 637L345 461L206 700H0L225 346Z"),
        "Y": (716, 0, "M0 0H117C186 0 223 27 254 94L363 308L510 0H716L460 451V534C460 650 377 699 256 714V451Z"),
        "Z": (654, 20, "M10 0H606V70C606 117 589 149 553 194L266 540H614V700H0V636C0 587 13 553 51 507L342 160H10Z"),
        # Punctuation and numerals — GPT-6.3 Astra
        ".": (264, 25, round_bowl(0, 500, 214, 210)),
        ",": (270, 25, "M0 702V500H220V598C220 752 148 824 9 840V766C70 751 88 727 91 702Z"),
        "-": (402, 34, "M0 300H334V450H0Z"),
        ":": (264, 25, round_bowl(0, 168, 214, 210) + round_bowl(0, 500, 214, 210)),
        "'": (238, 23, "M0 0H192V95C192 220 131 272 0 284Z"),
        "!": (310, 47, "M0 0H216L186 439H30Z" + round_bowl(1, 500, 214, 210)),
        "?": (579, 17, "M8 109C64 38 144 -12 272 -12C443 -12 544 62 544 184C544 352 359 349 359 447H176C167 279 352 295 352 199C352 164 322 141 262 141C160 141 100 221 8 230Z" + round_bowl(160, 500, 214, 210)),
        "0": (655, 23, round_bowl(0, -12, 609, 724) + cutout(194, 142, 221, 416)),
        "1": (433, 16, "M0 104C82 94 160 57 199 0H369V700H169V202C119 233 57 250 0 251Z"),
        "2": (607, 20, "M23 88C94 23 179 -12 288 -12C459 -12 562 73 562 208C562 346 425 416 267 539H566V700H0V628C0 545 35 499 117 433C247 330 363 270 363 210C363 166 330 146 269 146C171 146 118 229 23 242Z"),
        "3": (612, 17, "M21 72C86 14 162 -12 284 -12C456 -12 558 64 558 181C558 257 522 310 448 336C535 366 574 413 574 500C574 637 451 712 273 712C155 712 68 682 0 631V467C89 475 146 560 271 560C338 560 376 534 376 492C376 441 335 414 246 414H173V272H248C320 272 357 249 357 208C357 164 326 142 267 142C169 142 98 213 21 231Z"),
        "4": (660, 15, "M0 423L304 0H544V401H626V551H544V700H357V551H0Z M186 401H357V155Z"),
        "5": (612, 18, "M42 0H544V155H197L188 266C221 245 264 232 321 232C471 232 569 321 569 465C569 624 456 712 274 712C155 712 68 684 0 630V477C93 488 156 560 261 560C331 560 374 525 374 467C374 408 340 373 277 373C229 373 195 397 183 422L20 381Z"),
        "6": (641, 20, "M553 87L550 224C465 215 420 144 328 144C232 144 191 201 185 294C224 258 277 237 345 237C490 237 596 326 596 459C596 614 488 712 308 712C104 712 0 586 0 362C0 120 125 -12 327 -12C421 -12 506 26 553 87Z" + cutout(196, 371, 210, 199)),
        "7": (589, 14, "M0 0H558V105C558 208 327 478 298 700H92C120 493 290 285 349 167H0Z"),
        "8": (641, 23, "M0 503C0 415 43 360 118 333C55 302 28 252 28 184C28 64 129 -12 297 -12C464 -12 566 64 566 184C566 252 539 302 476 333C550 360 594 415 594 503C594 637 486 712 297 712C108 712 0 637 0 503Z" + cutout(206, 125, 182, 156) + cutout(190, 405, 214, 169)),
        "9": (641, 22, "M42 613L46 476C131 485 176 556 268 556C364 556 405 499 411 406C372 442 319 463 251 463C106 463 0 374 0 241C0 86 108 -12 288 -12C492 -12 596 114 596 338C596 580 471 712 269 712C175 712 89 674 42 613Z" + cutout(190, 130, 210, 199)),
    }


def name(c):
    return "uni%04X" % ord(c)


def design():
    # The same outlines produced different OTF bytes and broke the artwork
    # check when built with a different FontTools. Found and fixed by GPT-6.3 Astra.
    pin = Path(__file__).with_name("requirements.txt").read_text().split()[0]
    if pin != f"fonttools=={fontTools.__version__}":
        raise SystemExit(f"Use {pin} to build the display font. Run bash docs/type/prepare.sh.")
    outlines_by_character = outlines()
    font = FontBuilder(1000, isTTF=False)
    font.font["head"].macStyle = 1
    font.font.recalcTimestamp = False
    # Fixed OpenType dates make fresh builds byte-identical. — GPT-6.3 Astra
    font.font["head"].created = font.font["head"].modified = 3880483200
    chars = {ord(c): name(c) for c in outlines_by_character}
    chars.update({0x2019: name("'"), 0xa0: name(" "), 0x2011: name("-")})
    font.setupGlyphOrder([".notdef"] + [name(c) for c in outlines_by_character])
    font.setupCharacterMap(chars)
    metrics, shapes = {}, {}
    for c, (advance, left, path) in {None: (580, 40, "M0 0H500V700H0Z M60 640H440V60H60Z"),
                                      **outlines_by_character}.items():
        glyph = name(c) if c else ".notdef"
        pen = RecordingPen()
        if path:
            parse_path(path, pen)
        bounds = BoundsPen(None)
        pen.replay(bounds)
        x, y, right, _ = bounds.bounds or (0, 0, 0, 0)
        scale_x, scale_y, offset = 1, 1, 700
        if c == "H":
            # Keep the icon's stroke endings intact. Fit the two shoulders
            # between cap and baseline and let the tapered tail fall below it.
            scale_x = (advance - 2 * left) / (right - x)
            baseline = max(points[0][1] for op, points in pen.value if op == 'lineTo')
            scale_y = 700 / (baseline - y)
            offset += y * scale_y
        drawing = T2CharStringPen(advance, None)
        pen.replay(TransformPen(drawing, (scale_x, 0, 0, -scale_y, left - x * scale_x, offset)))
        metrics[glyph] = advance, left
        shapes[glyph] = drawing.getCharString()
    font.setupHorizontalMetrics(metrics)
    font.setupHorizontalHeader(ascent=786, descent=-226, lineGap=0)
    font.setupNameTable({"familyName": NAME, "styleName": "Black",
                         "uniqueFontIdentifier": PS_NAME + "-1.0",
                         "fullName": NAME + " Black", "psName": PS_NAME, "version": "Version 1.000",
                         "licenseDescription": f"See the {PRODUCT} project license."})
    font.setupOS2(sTypoAscender=786, sTypoDescender=-226, sTypoLineGap=0, usWinAscent=786, usWinDescent=226,
                  sxHeight=536, sCapHeight=700, usWeightClass=900, fsSelection=0x20)
    font.setupPost()
    font.setupCFF(PS_NAME, {"FullName": NAME + " Black", "FamilyName": NAME,
                             "Weight": "Black", "version": "1.0"}, shapes, {})
    # Optical pairs, especially the white space below the fork of Y. — GPT-6.3 Astra
    pairs = {
        "Yo": -55, "Ye": -49, "Ya": -44, "Yu": -28, "Yi": -11,
        "Te": -42, "Ta": -49, "To": -46, "Tr": -29, "Ty": -21,
        "Vo": -36, "Ve": -34, "Va": -33, "Wa": -24, "Wo": -24,
        "Av": -19, "Aw": -15, "AT": -47, "AY": -60, "AV": -54,
        "Fo": -22, "Fa": -24, "Pa": -19, "Ke": -15, "Ho": -7,
        "ey": -12, "by": -15, "vo": -14, "ve": -12, "va": -10,
        "co": -6, "ce": -6, "ac": -5, "ry": 9, "rt": 6, "ot": -5,
        "ro": -14, "ra": -7, "re": -12, "o.": -5, "r.": -26, "y.": -25,
    }
    feature = "\n".join(f"pos {name(a)} {name(b)} {value};" for (a, b), value in pairs.items())
    addOpenTypeFeaturesFromString(font.font, "feature kern {\n" + feature + "\n} kern;")
    data = io.BytesIO()
    font.save(data)
    return data.getvalue()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--out", type=Path, default=Path("docs/hey-mac.otf"))
    args = parser.parse_args()
    data = design()
    if args.check:
        if not args.out.is_file() or data != args.out.read_bytes():
            raise SystemExit("Regenerate the website font from its outlines and app icon.")
    else:
        args.out.write_bytes(data)
    print(f"{NAME}: {len(data)} bytes")
