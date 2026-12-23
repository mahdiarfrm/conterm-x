/// How the terminal lets the desktop through.
enum TerminalSheet {
    /// How much of what is behind is covered. Less, and the palette's greys
    /// drop under 4.5:1 with a white window behind (`DefaultColorsTests`).
    static let cover = 0.82
}
