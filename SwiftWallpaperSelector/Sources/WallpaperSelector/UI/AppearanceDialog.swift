import SwiftUI
import AppKit


/// The Appearance sheet of the main window.
///
/// The sheet has no fixed height: the body grows with its content and
/// scrolls when it is longer, so the OK button always stays reachable.
struct AppearanceSheet: View {
    var body: some View {
        AppearanceDialog()
            .frame(width: 420)
    }
}

struct AppearanceDialog: View {
    @EnvironmentObject var settingsViewModel: SettingsViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var matchSystemAppearance = false
    @State private var lightThemeID: String?
    @State private var darkThemeID: String?
    @State private var lightWallpaper: String?
    @State private var darkWallpaper: String?

    var body: some View {
        VStack(spacing: 20) {
            // The body scrolls, so a body that is longer than the sheet
            // cannot push the OK button out of it. The button stays outside
            // the scroll area, so it is always reachable.
            ScrollView {
                VStack(spacing: 20) {
                    Text("Light & Dark Wallpaper")
                        .font(.headline)

                    Text("The light pin belongs to \"\(lightScopeName)\" and the dark pin to \"\(darkScopeName)\".")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)

                    Divider()

                    Toggle(isOn: $matchSystemAppearance) {
                        Label("Match System Appearance", systemImage: "circle.lefthalf.filled")
                    }
                    .toggleStyle(.switch)

                    VStack(alignment: .leading, spacing: 12) {
                            Text("Light Theme")
                                .font(.subheadline)
                                .foregroundColor(.secondary)

                            Picker("Light Theme", selection: $lightThemeID) {
                                Text("None").tag(Optional<String>.none as String?)
                                ForEach(settingsViewModel.themes) { theme in
                                    Text(theme.displayName).tag(Optional(theme.id))
                                }
                            }
                            .pickerStyle(.menu)
                            .onChange(of: lightThemeID) { newValue in
                                lightWallpaper = settingsViewModel.appearancePin(forThemeID: newValue, dark: false)
                            }

                            Text("Dark Theme")
                                .font(.subheadline)
                                .foregroundColor(.secondary)

                            Picker("Dark Theme", selection: $darkThemeID) {
                                Text("None").tag(Optional<String>.none as String?)
                                ForEach(settingsViewModel.themes) { theme in
                                    Text(theme.displayName).tag(Optional(theme.id))
                                }
                            }
                            .pickerStyle(.menu)
                            .onChange(of: darkThemeID) { newValue in
                                darkWallpaper = settingsViewModel.appearancePin(forThemeID: newValue, dark: true)
                            }

                            Divider()

                            Text("Optionally pin an exact image for each appearance.")
                                .font(.subheadline)
                                .foregroundColor(.secondary)

                            HStack {
                                Text("Light Wallpaper")
                                Spacer()
                                Menu {
                                    Button("None") { lightWallpaper = nil }
                                    Divider()
                                    ForEach(settingsViewModel.appearancePinImages(forThemeID: lightThemeID), id: \.self) { url in
                                        Button(action: { lightWallpaper = url.path }) {
                                            Text(url.lastPathComponent)
                                        }
                                    }
                                } label: {
                                    Text(lightWallpaper == nil ? "None" : (lightWallpaper! as NSString).lastPathComponent)
                                        .frame(minWidth: 120, alignment: .trailing)
                                }
                            }

                            HStack {
                                Text("Dark Wallpaper")
                                Spacer()
                                Menu {
                                    Button("None") { darkWallpaper = nil }
                                    Divider()
                                    ForEach(settingsViewModel.appearancePinImages(forThemeID: darkThemeID), id: \.self) { url in
                                        Button(action: { darkWallpaper = url.path }) {
                                            Text(url.lastPathComponent)
                                        }
                                    }
                                } label: {
                                    Text(darkWallpaper == nil ? "None" : (darkWallpaper! as NSString).lastPathComponent)
                                        .frame(minWidth: 120, alignment: .trailing)
                                }
                            }
                    }
                    .padding(.horizontal)
                }
            }
            // The sheet grows with its body, but a body that is longer than
            // the cap scrolls instead of pushing the OK button off the sheet.
            .frame(minHeight: 220, maxHeight: 400)

            HStack(spacing: 8) {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.escape)

                Button(action: save) {
                    Text("OK")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .onAppear {
            matchSystemAppearance = settingsViewModel.matchSystemAppearance
            lightThemeID = settingsViewModel.appearanceLightThemeID
            darkThemeID = settingsViewModel.appearanceDarkThemeID
            lightWallpaper = settingsViewModel.appearancePin(forThemeID: lightThemeID, dark: false)
            darkWallpaper = settingsViewModel.appearancePin(forThemeID: darkThemeID, dark: true)
        }
    }

    private func save() {
        settingsViewModel.setMatchSystemAppearance(matchSystemAppearance)
        settingsViewModel.setAppearanceConfiguration(
            lightThemeID: lightThemeID,
            darkThemeID: darkThemeID,
            lightWallpaper: lightWallpaper,
            darkWallpaper: darkWallpaper
        )
        dismiss()
    }

    /// The name of the scope the light pin is stored in.
    private var lightScopeName: String {
        scopeName(forThemeID: lightThemeID)
    }

    /// The name of the scope the dark pin is stored in.
    private var darkScopeName: String {
        scopeName(forThemeID: darkThemeID)
    }

    private func scopeName(forThemeID themeID: String?) -> String {
        guard let themeID,
              let theme = settingsViewModel.themes.first(where: { $0.id == themeID }) else {
            return "All Folders"
        }
        return theme.displayName
    }
}
