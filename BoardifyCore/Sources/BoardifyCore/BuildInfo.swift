public enum BuildInfo {
    public static let productName = "Starboard"
    /// The one App Store entry of Starboard on iPhone, iPad and Mac.
    public static let appStoreID = "6822067911"
    static let cloudKitContainerIdentifier = "iCloud.com.buildingvibes.boardify"
    public static let appGroupIdentifier = BuildIdentity.current.appGroupIdentifier
    /// The kind of the Today widget, shared by the apps, the widgets and the check-off intent.
    public static let todayWidgetKind = "BoardifyTodayWidget"
}
