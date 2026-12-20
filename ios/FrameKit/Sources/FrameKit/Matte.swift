/// Mattes are `style_colour`, e.g. `modern_warm`, or `none`. Same lists as frameart/tv.py.
public enum Matte {
    public static let styles = ["modernthin", "modern", "modernwide", "flexible", "shadowbox"]
    public static let colors = ["black", "neutral", "antique", "warm", "polar", "sand", "seafoam", "sage", "burgandy",
                                "navy", "apricot", "byzantine", "lavender", "redorange", "skyblue", "turquoise"]

    /// Normalises a matte id, or throws for one the TV wouldn't know.
    public static func validate(_ matte: String?) throws -> String {
        guard let m = matte, !m.isEmpty, m != "none" else { return "none" }
        let parts = m.split(separator: "_", maxSplits: 1).map(String.init)
        if parts.count == 2, styles.contains(parts[0]), colors.contains(parts[1]) { return m }
        throw FrameError.invalidMatte(m)
    }
}
