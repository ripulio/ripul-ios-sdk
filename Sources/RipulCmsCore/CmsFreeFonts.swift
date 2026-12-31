// Written by tools/cms-fonts.py from the web's cmsFonts.builtin.json. Change that, and run it again.

/// The free fonts a site can name and every platform can fetch (Google Fonts), and the one that stands in for each of Apple's where a
/// device lacks it.
public enum CmsFreeFonts {
    public enum Kind: Sendable { case sans, serif, mono }

    /// Where each one's files are, by weight.
    public static func files(of family: String) -> [String: String]? {
        table[family.lowercased()]?.files.mapValues { "https://fonts.gstatic.com/s/" + $0 }
    }
    public static func kind(of family: String) -> Kind? { table[family.lowercased()]?.kind }

    /// Their names, in order.
    public static let names = all.keys.sorted()
    /// The fonts of Apple's that one stands in for.
    public static let apples = ["Avenir Next", "Avenir", "Helvetica Neue", "Helvetica", "Arial", "Futura", "Gill Sans", "Verdana", "Georgia", "Times New Roman", "Times", "Baskerville", "Palatino", "Courier New", "Courier", "Menlo", "Monaco"]
    /// By the font's name in lower case. `size` is how large the stand-in is drawn for the two to take up the same room.
    public static let standIns: [String: (family: String, size: Double)] = [
        "avenir next": ("Nunito Sans", 1),
        "avenir": ("Nunito Sans", 1),
        "helvetica neue": ("Arimo", 1),
        "helvetica": ("Arimo", 1),
        "arial": ("Arimo", 1),
        "futura": ("Jost", 1.07),
        "gill sans": ("Cabin", 1),
        "verdana": ("Open Sans", 1.07),
        "georgia": ("Gelasio", 1),
        "times new roman": ("Tinos", 1),
        "times": ("Tinos", 1),
        "baskerville": ("Libre Baskerville", 0.8),
        "palatino": ("Lora", 0.95),
        "courier new": ("Cousine", 1),
        "courier": ("Cousine", 1),
        "menlo": ("Source Code Pro", 1),
        "monaco": ("Source Code Pro", 1),
    ]

    private static let table = Dictionary(uniqueKeysWithValues: all.map { ($0.key.lowercased(), (kind: $0.value.0, files: $0.value.1)) })
    private static let all: [String: (Kind, [String: String])] = [
        "Arimo": (.sans, ["400": "arimo/v36/P5sfzZCDf9_T_3cV7NCUECyoxNk37cxsBw.ttf", "500": "arimo/v36/P5sfzZCDf9_T_3cV7NCUECyoxNk338xsBw.ttf", "600": "arimo/v36/P5sfzZCDf9_T_3cV7NCUECyoxNk3M8tsBw.ttf", "700": "arimo/v36/P5sfzZCDf9_T_3cV7NCUECyoxNk3CstsBw.ttf"]),
        "Cabin": (.sans, ["400": "cabin/v35/u-4X0qWljRw-PfU81xCKCpdpbgZJl6XFpfEd7eA9BIxxkV2EL7E.ttf", "500": "cabin/v35/u-4X0qWljRw-PfU81xCKCpdpbgZJl6XFpfEd7eA9BIxxkW-EL7E.ttf", "600": "cabin/v35/u-4X0qWljRw-PfU81xCKCpdpbgZJl6XFpfEd7eA9BIxxkYODL7E.ttf", "700": "cabin/v35/u-4X0qWljRw-PfU81xCKCpdpbgZJl6XFpfEd7eA9BIxxkbqDL7E.ttf"]),
        "Cousine": (.mono, ["400": "cousine/v31/d6lIkaiiRdih4SpPzSM.ttf", "700": "cousine/v31/d6lNkaiiRdih4SpP9Z8K6T4.ttf"]),
        "DM Sans": (.sans, ["400": "dmsans/v17/rP2tp2ywxg089UriI5-g4vlH9VoD8CmcqZG40F9JadbnoEwAopxhTg.ttf", "500": "dmsans/v17/rP2tp2ywxg089UriI5-g4vlH9VoD8CmcqZG40F9JadbnoEwAkJxhTg.ttf", "600": "dmsans/v17/rP2tp2ywxg089UriI5-g4vlH9VoD8CmcqZG40F9JadbnoEwAfJthTg.ttf", "700": "dmsans/v17/rP2tp2ywxg089UriI5-g4vlH9VoD8CmcqZG40F9JadbnoEwARZthTg.ttf"]),
        "Figtree": (.sans, ["400": "figtree/v9/_Xmz-HUzqDCFdgfMsYiV_F7wfS-Bs_d_QF5e.ttf", "500": "figtree/v9/_Xmz-HUzqDCFdgfMsYiV_F7wfS-Bs_dNQF5e.ttf", "600": "figtree/v9/_Xmz-HUzqDCFdgfMsYiV_F7wfS-Bs_ehR15e.ttf", "700": "figtree/v9/_Xmz-HUzqDCFdgfMsYiV_F7wfS-Bs_eYR15e.ttf"]),
        "Gelasio": (.serif, ["400": "gelasio/v14/cIfiMaFfvUQxTTqS3iKJkLGbI41wQL8Ilycs.ttf", "500": "gelasio/v14/cIfiMaFfvUQxTTqS3iKJkLGbI41wQL86lycs.ttf", "600": "gelasio/v14/cIfiMaFfvUQxTTqS3iKJkLGbI41wQL_WkCcs.ttf", "700": "gelasio/v14/cIfiMaFfvUQxTTqS3iKJkLGbI41wQL_vkCcs.ttf"]),
        "Inter": (.sans, ["400": "inter/v21/UcCO3FwrK3iLTeHuS_nVMrMxCp50SjIw2boKoduKmMEVuLyfMZg.ttf", "500": "inter/v21/UcCO3FwrK3iLTeHuS_nVMrMxCp50SjIw2boKoduKmMEVuI6fMZg.ttf", "600": "inter/v21/UcCO3FwrK3iLTeHuS_nVMrMxCp50SjIw2boKoduKmMEVuGKYMZg.ttf", "700": "inter/v21/UcCO3FwrK3iLTeHuS_nVMrMxCp50SjIw2boKoduKmMEVuFuYMZg.ttf"]),
        "Jost": (.sans, ["400": "jost/v20/92zPtBhPNqw79Ij1E865zBUv7myjJQVG.ttf", "500": "jost/v20/92zPtBhPNqw79Ij1E865zBUv7myRJQVG.ttf", "600": "jost/v20/92zPtBhPNqw79Ij1E865zBUv7mx9IgVG.ttf", "700": "jost/v20/92zPtBhPNqw79Ij1E865zBUv7mxEIgVG.ttf"]),
        "Lato": (.sans, ["400": "lato/v25/S6uyw4BMUTPHvxk.ttf", "700": "lato/v25/S6u9w4BMUTPHh6UVew8.ttf"]),
        "Libre Baskerville": (.serif, ["400": "librebaskerville/v24/kmKUZrc3Hgbbcjq75U4uslyuy4kn0olVQ-LglH6T17uj8Q4SCQ.ttf", "500": "librebaskerville/v24/kmKUZrc3Hgbbcjq75U4uslyuy4kn0olVQ-LglH6T17ujww4SCQ.ttf", "600": "librebaskerville/v24/kmKUZrc3Hgbbcjq75U4uslyuy4kn0olVQ-LglH6T17ujLwkSCQ.ttf", "700": "librebaskerville/v24/kmKUZrc3Hgbbcjq75U4uslyuy4kn0olVQ-LglH6T17ujFgkSCQ.ttf"]),
        "Lora": (.serif, ["400": "lora/v37/0QI6MX1D_JOuGQbT0gvTJPa787weuyJG.ttf", "500": "lora/v37/0QI6MX1D_JOuGQbT0gvTJPa787wsuyJG.ttf", "600": "lora/v37/0QI6MX1D_JOuGQbT0gvTJPa787zAvCJG.ttf", "700": "lora/v37/0QI6MX1D_JOuGQbT0gvTJPa787z5vCJG.ttf"]),
        "Manrope": (.sans, ["400": "manrope/v23/xn7_YHE41ni1AdIRqAuZuw1Bx9mbZk79FO_F.ttf", "500": "manrope/v23/xn7_YHE41ni1AdIRqAuZuw1Bx9mbZk7PFO_F.ttf", "600": "manrope/v23/xn7_YHE41ni1AdIRqAuZuw1Bx9mbZk4jE-_F.ttf", "700": "manrope/v23/xn7_YHE41ni1AdIRqAuZuw1Bx9mbZk4aE-_F.ttf"]),
        "Merriweather": (.serif, ["400": "merriweather/v33/u-4D0qyriQwlOrhSvowK_l5UcA6zuSYEqOzpPe3HOZJ5eX1WtLaQwmYiScCmDxhtNOKl8yDr3icqEw.ttf", "500": "merriweather/v33/u-4D0qyriQwlOrhSvowK_l5UcA6zuSYEqOzpPe3HOZJ5eX1WtLaQwmYiScCmDxhtNOKl8yDr7CcqEw.ttf", "600": "merriweather/v33/u-4D0qyriQwlOrhSvowK_l5UcA6zuSYEqOzpPe3HOZJ5eX1WtLaQwmYiScCmDxhtNOKl8yDrACAqEw.ttf", "700": "merriweather/v33/u-4D0qyriQwlOrhSvowK_l5UcA6zuSYEqOzpPe3HOZJ5eX1WtLaQwmYiScCmDxhtNOKl8yDrOSAqEw.ttf"]),
        "Montserrat": (.sans, ["400": "montserrat/v31/JTUHjIg1_i6t8kCHKm4532VJOt5-QNFgpCtr6Ew-.ttf", "500": "montserrat/v31/JTUHjIg1_i6t8kCHKm4532VJOt5-QNFgpCtZ6Ew-.ttf", "600": "montserrat/v31/JTUHjIg1_i6t8kCHKm4532VJOt5-QNFgpCu170w-.ttf", "700": "montserrat/v31/JTUHjIg1_i6t8kCHKm4532VJOt5-QNFgpCuM70w-.ttf"]),
        "Mulish": (.sans, ["400": "mulish/v18/1Ptyg83HX_SGhgqO0yLcmjzUAuWexZNRwaA.ttf", "500": "mulish/v18/1Ptyg83HX_SGhgqO0yLcmjzUAuWexaFRwaA.ttf", "600": "mulish/v18/1Ptyg83HX_SGhgqO0yLcmjzUAuWexU1WwaA.ttf", "700": "mulish/v18/1Ptyg83HX_SGhgqO0yLcmjzUAuWexXRWwaA.ttf"]),
        "Nunito": (.sans, ["400": "nunito/v32/XRXI3I6Li01BKofiOc5wtlZ2di8HDLshRTM.ttf", "500": "nunito/v32/XRXI3I6Li01BKofiOc5wtlZ2di8HDIkhRTM.ttf", "600": "nunito/v32/XRXI3I6Li01BKofiOc5wtlZ2di8HDGUmRTM.ttf", "700": "nunito/v32/XRXI3I6Li01BKofiOc5wtlZ2di8HDFwmRTM.ttf"]),
        "Nunito Sans": (.sans, ["400": "nunitosans/v19/pe1mMImSLYBIv1o4X1M8ce2xCx3yop4tQpF_MeTm0lfGWVpNn64CL7U8upHZIbMV51Q42ptCp5F5bxqqtQ1yiU4G1ilntA.ttf", "500": "nunitosans/v19/pe1mMImSLYBIv1o4X1M8ce2xCx3yop4tQpF_MeTm0lfGWVpNn64CL7U8upHZIbMV51Q42ptCp5F5bxqqtQ1yiU4G5ClntA.ttf", "600": "nunitosans/v19/pe1mMImSLYBIv1o4X1M8ce2xCx3yop4tQpF_MeTm0lfGWVpNn64CL7U8upHZIbMV51Q42ptCp5F5bxqqtQ1yiU4GCC5ntA.ttf", "700": "nunitosans/v19/pe1mMImSLYBIv1o4X1M8ce2xCx3yop4tQpF_MeTm0lfGWVpNn64CL7U8upHZIbMV51Q42ptCp5F5bxqqtQ1yiU4GMS5ntA.ttf"]),
        "Open Sans": (.sans, ["400": "opensans/v44/memSYaGs126MiZpBA-UvWbX2vVnXBbObj2OVZyOOSr4dVJWUgsjZ0C4n.ttf", "500": "opensans/v44/memSYaGs126MiZpBA-UvWbX2vVnXBbObj2OVZyOOSr4dVJWUgsjr0C4n.ttf", "600": "opensans/v44/memSYaGs126MiZpBA-UvWbX2vVnXBbObj2OVZyOOSr4dVJWUgsgH1y4n.ttf", "700": "opensans/v44/memSYaGs126MiZpBA-UvWbX2vVnXBbObj2OVZyOOSr4dVJWUgsg-1y4n.ttf"]),
        "Outfit": (.sans, ["400": "outfit/v15/QGYyz_MVcBeNP4NjuGObqx1XmO1I4TC1C4E.ttf", "500": "outfit/v15/QGYyz_MVcBeNP4NjuGObqx1XmO1I4QK1C4E.ttf", "600": "outfit/v15/QGYyz_MVcBeNP4NjuGObqx1XmO1I4e6yC4E.ttf", "700": "outfit/v15/QGYyz_MVcBeNP4NjuGObqx1XmO1I4deyC4E.ttf"]),
        "Playfair Display": (.serif, ["400": "playfairdisplay/v40/nuFvD-vYSZviVYUb_rj3ij__anPXJzDwcbmjWBN2PKdFvUDQ.ttf", "500": "playfairdisplay/v40/nuFvD-vYSZviVYUb_rj3ij__anPXJzDwcbmjWBN2PKd3vUDQ.ttf", "600": "playfairdisplay/v40/nuFvD-vYSZviVYUb_rj3ij__anPXJzDwcbmjWBN2PKebukDQ.ttf", "700": "playfairdisplay/v40/nuFvD-vYSZviVYUb_rj3ij__anPXJzDwcbmjWBN2PKeiukDQ.ttf"]),
        "Plus Jakarta Sans": (.sans, ["400": "plusjakartasans/v12/LDIbaomQNQcsA88c7O9yZ4KMCoOg4IA6-91aHEjcWuA_qU7NSg.ttf", "500": "plusjakartasans/v12/LDIbaomQNQcsA88c7O9yZ4KMCoOg4IA6-91aHEjcWuA_m07NSg.ttf", "600": "plusjakartasans/v12/LDIbaomQNQcsA88c7O9yZ4KMCoOg4IA6-91aHEjcWuA_d0nNSg.ttf", "700": "plusjakartasans/v12/LDIbaomQNQcsA88c7O9yZ4KMCoOg4IA6-91aHEjcWuA_TknNSg.ttf"]),
        "Poppins": (.sans, ["400": "poppins/v24/pxiEyp8kv8JHgFVrFJA.ttf", "500": "poppins/v24/pxiByp8kv8JHgFVrLGT9V1s.ttf", "600": "poppins/v24/pxiByp8kv8JHgFVrLEj6V1s.ttf", "700": "poppins/v24/pxiByp8kv8JHgFVrLCz7V1s.ttf"]),
        "Raleway": (.sans, ["400": "raleway/v37/1Ptxg8zYS_SKggPN4iEgvnHyvveLxVvaooCP.ttf", "500": "raleway/v37/1Ptxg8zYS_SKggPN4iEgvnHyvveLxVvoooCP.ttf", "600": "raleway/v37/1Ptxg8zYS_SKggPN4iEgvnHyvveLxVsEpYCP.ttf", "700": "raleway/v37/1Ptxg8zYS_SKggPN4iEgvnHyvveLxVs9pYCP.ttf"]),
        "Roboto": (.sans, ["400": "roboto/v51/KFOMCnqEu92Fr1ME7kSn66aGLdTylUAMQXC89YmC2DPNWubEbWmT.ttf", "500": "roboto/v51/KFOMCnqEu92Fr1ME7kSn66aGLdTylUAMQXC89YmC2DPNWub2bWmT.ttf", "600": "roboto/v51/KFOMCnqEu92Fr1ME7kSn66aGLdTylUAMQXC89YmC2DPNWuYaammT.ttf", "700": "roboto/v51/KFOMCnqEu92Fr1ME7kSn66aGLdTylUAMQXC89YmC2DPNWuYjammT.ttf"]),
        "Rubik": (.sans, ["400": "rubik/v31/iJWZBXyIfDnIV5PNhY1KTN7Z-Yh-B4i1UA.ttf", "500": "rubik/v31/iJWZBXyIfDnIV5PNhY1KTN7Z-Yh-NYi1UA.ttf", "600": "rubik/v31/iJWZBXyIfDnIV5PNhY1KTN7Z-Yh-2Y-1UA.ttf", "700": "rubik/v31/iJWZBXyIfDnIV5PNhY1KTN7Z-Yh-4I-1UA.ttf"]),
        "Source Code Pro": (.mono, ["400": "sourcecodepro/v32/HI_diYsKILxRpg3hIP6sJ7fM7PqPMcMnZFqUwX28DMyQhM4.ttf", "500": "sourcecodepro/v32/HI_diYsKILxRpg3hIP6sJ7fM7PqPMcMnZFqUwX28DP6QhM4.ttf", "600": "sourcecodepro/v32/HI_diYsKILxRpg3hIP6sJ7fM7PqPMcMnZFqUwX28DBKXhM4.ttf", "700": "sourcecodepro/v32/HI_diYsKILxRpg3hIP6sJ7fM7PqPMcMnZFqUwX28DCuXhM4.ttf"]),
        "Source Sans 3": (.sans, ["400": "sourcesans3/v20/nwpBtKy2OAdR1K-IwhWudF-R9QMylBJAV3Bo8Ky461EN.ttf", "500": "sourcesans3/v20/nwpBtKy2OAdR1K-IwhWudF-R9QMylBJAV3Bo8KyK61EN.ttf", "600": "sourcesans3/v20/nwpBtKy2OAdR1K-IwhWudF-R9QMylBJAV3Bo8Kxm7FEN.ttf", "700": "sourcesans3/v20/nwpBtKy2OAdR1K-IwhWudF-R9QMylBJAV3Bo8Kxf7FEN.ttf"]),
        "Source Serif 4": (.serif, ["400": "sourceserif4/v15/vEFy2_tTDB4M7-auWDN0ahZJW3IX2ih5nk3AucvUHf6OAVIJmeUDygwjihdqrhw.ttf", "500": "sourceserif4/v15/vEFy2_tTDB4M7-auWDN0ahZJW3IX2ih5nk3AucvUHf6OAVIJmeUDygwjiiVqrhw.ttf", "600": "sourceserif4/v15/vEFy2_tTDB4M7-auWDN0ahZJW3IX2ih5nk3AucvUHf6OAVIJmeUDygwjisltrhw.ttf", "700": "sourceserif4/v15/vEFy2_tTDB4M7-auWDN0ahZJW3IX2ih5nk3AucvUHf6OAVIJmeUDygwjivBtrhw.ttf"]),
        "Tinos": (.serif, ["400": "tinos/v26/buE4poGnedXvwgX8.ttf", "700": "tinos/v26/buE1poGnedXvwj1AW0Fp.ttf"]),
        "Work Sans": (.sans, ["400": "worksans/v24/QGY_z_wNahGAdqQ43RhVcIgYT2Xz5u32K0nXNig.ttf", "500": "worksans/v24/QGY_z_wNahGAdqQ43RhVcIgYT2Xz5u32K3vXNig.ttf", "600": "worksans/v24/QGY_z_wNahGAdqQ43RhVcIgYT2Xz5u32K5fQNig.ttf", "700": "worksans/v24/QGY_z_wNahGAdqQ43RhVcIgYT2Xz5u32K67QNig.ttf"]),
    ]
}
