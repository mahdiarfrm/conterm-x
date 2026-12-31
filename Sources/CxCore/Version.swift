extension Cx {
    /// The release that this is, as in Resources/Info.plist, raised together with
    /// it. The tools can't look it up: on Linux nothing beside them has it, and a
    /// server that runs on may find the plist of a newer app.
    public static let version = "0.33.1"
}
