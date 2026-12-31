#!/usr/bin/env python3
"""The free fonts a CMS site can name, for the iPhone (Sources/RipulCmsCore/CmsFreeFonts.swift) and for Android (CmsFreeFonts.kt in
the Android SDK), from the web's cmsFonts.builtin.json. Run it when that changes: python3 tools/cms-fonts.py (CmsThemePlatformsTests
holds each of them to it)."""
import json
import pathlib

SDK = pathlib.Path(__file__).resolve().parent.parent
TABLE = SDK.parent / "chrome-extension/packages/shared-types/src/cmsFonts.builtin.json"
OUT = SDK / "Sources/RipulCmsCore/CmsFreeFonts.swift"
ANDROID = SDK.parent / "ripul-android-sdk/ripul/src/main/java/io/ripul/sdk/theme/CmsFreeFonts.kt"
HOST = "https://fonts.gstatic.com/s/"

table = json.loads(TABLE.read_text())
lines, kotlin = [], []
for name, font in table["families"].items():
    files = []
    for weight, url in font["files"].items():
        assert url.startswith(HOST), url
        files.append(f'"{weight}": "{url[len(HOST):]}"')
    lines.append(f'        "{name}": (.{font["kind"]}, [{", ".join(files)}]),')
    kotlin.append(f'        "{name.lower()}" to Family(Kind.{font["kind"].capitalize()}, mapOf({", ".join(f"{w} to {q}" for w, q in (f.replace(chr(34), "", 2).split(": ", 1) for f in files))})),')
stand_ins = [f'        "{name.lower()}": ("{to["family"]}", {to.get("size", 1)}),' for name, to in table["standIns"].items()]
names = ", ".join(f'"{name}"' for name in table["standIns"])

OUT.write_text(f"""// Written by tools/cms-fonts.py from the web's cmsFonts.builtin.json. Change that, and run it again.

/// The free fonts a site can name and every platform can fetch (Google Fonts), and the one that stands in for each of Apple's where a
/// device lacks it.
public enum CmsFreeFonts {{
    public enum Kind: Sendable {{ case sans, serif, mono }}

    /// Where each one's files are, by weight.
    public static func files(of family: String) -> [String: String]? {{
        table[family.lowercased()]?.files.mapValues {{ "{HOST}" + $0 }}
    }}
    public static func kind(of family: String) -> Kind? {{ table[family.lowercased()]?.kind }}

    /// Their names, in order.
    public static let names = all.keys.sorted()
    /// The fonts of Apple's that one stands in for.
    public static let apples = [{names}]
    /// By the font's name in lower case. `size` is how large the stand-in is drawn for the two to take up the same room.
    public static let standIns: [String: (family: String, size: Double)] = [
{chr(10).join(stand_ins)}
    ]

    private static let table = Dictionary(uniqueKeysWithValues: all.map {{ ($0.key.lowercased(), (kind: $0.value.0, files: $0.value.1)) }})
    private static let all: [String: (Kind, [String: String])] = [
{chr(10).join(lines)}
    ]
}}
""")
kotlin_stand_ins = [f'        "{name.lower()}" to CmsThemeFonts.Choice("{to["family"]}", {float(to.get("size", 1))}),' for name, to in table["standIns"].items()]
ANDROID.write_text(f"""// Written by ripul-ios-sdk/tools/cms-fonts.py from the web's cmsFonts.builtin.json. Change that, and run it again.

package io.ripul.sdk.theme

/**
 * The free fonts a site can name and every platform can fetch (Google Fonts), and the one that stands in for each of Apple's, which no
 * Android phone has.
 */
object CmsFreeFonts {{
    enum class Kind {{ Sans, Serif, Mono }}
    private class Family(val kind: Kind, val files: Map<Int, String>)

    /** Where each one's files are, by weight. */
    fun files(family: String): Map<Int, String>? = families[family.lowercase()]?.files?.mapValues {{ "{HOST}" + it.value }}
    fun kind(family: String): Kind? = families[family.lowercase()]?.kind
    /** What stands in for a font of Apple's, and how large it is drawn for the two to take up the same room. */
    fun standIn(family: String): CmsThemeFonts.Choice? = standIns[family.lowercase()]

    private val standIns = mapOf(
{chr(10).join(kotlin_stand_ins)}
    )

    private val families = mapOf(
{chr(10).join(kotlin)}
    )
}}
""")
print(f"wrote {len(lines)} fonts and {len(stand_ins)} stand-ins to {OUT.relative_to(SDK)} and {ANDROID.name}")
