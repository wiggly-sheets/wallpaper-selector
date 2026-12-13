import SwiftUI
import AppKit


struct ThemesDialog: View {
    @EnvironmentObject var settingsViewModel: SettingsViewModel
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var showingAddTheme = false
    @State private var selectedThemeID: String?
    @State private var themeToDelete: String? = nil
    @State private var showingDeleteAlert = false
    @State private var themeToEdit: Theme? = nil
    @State private var showingEditTheme = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Themes")
                    .font(.headline)
                Spacer()
                Button(action: { showingAddTheme = true }) {
                    Image(systemName: "plus")
                }
                .buttonStyle(.borderless)
            }
            .padding()

            Divider()

            List {
                Section(header: Text("All Folders")) {
                    Button(action: {
                        selectedThemeID = nil
                    }) {
                        HStack {
                            Text("All Folders")
                            Spacer()
                            if selectedThemeID == nil {
                                Image(systemName: "checkmark")
                            }
                        }
                        .contentShape(Rectangle())
                    }
                }

                Section(header: Text("Themes")) {
                    ForEach(settingsViewModel.themes) { theme in
                        HStack {
                            Button {
                                selectedThemeID = theme.id
                            } label: {
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(theme.displayName)
                                            .font(.body)
                                        if !theme.folderPaths.isEmpty {
                                            Text(theme.folderPaths.map { ($0 as NSString).lastPathComponent }.joined(separator: ", "))
                                                .font(.caption)
                                                .foregroundColor(.secondary)
                                        } else {
                                            Text("No folders")
                                                .font(.caption)
                                                .foregroundColor(.secondary)
                                        }
                                    }
                                    Spacer()
                                    if selectedThemeID == theme.id {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity)

                            Button {
                                themeToEdit = theme
                                showingEditTheme = true
                            } label: {
                                Image(systemName: "pencil")
                            }
                            .buttonStyle(.borderless)
                            .help("Edit theme")

                            Button {
                                themeToDelete = theme.id
                                showingDeleteAlert = true
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundColor(.red)
                            }
                            .buttonStyle(.borderless)
                            .help("Delete theme")
                            .accessibilityLabel("Delete theme \(theme.displayName)")
                        }
                        .contentShape(Rectangle())
                    }
                }
            }
            .listStyle(.sidebar)
            .frame(minHeight: 160, maxHeight: 360)

            Button(action: {
                appState.setActiveTheme(selectedThemeID)
                dismiss()
            }) {
                Text("Apply")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .padding()
        }
        .frame(width: 440)
        .sheet(isPresented: $showingAddTheme) {
            AddThemeView(availableFolders: settingsViewModel.folderPaths) { theme in
                settingsViewModel.addTheme(theme)
            }
        }
        .sheet(isPresented: $showingEditTheme, onDismiss: { themeToEdit = nil }) {
            if let theme = themeToEdit {
                EditThemeView(
                    theme: theme,
                    availableFolders: settingsViewModel.folderPaths
                ) { updated in
                    settingsViewModel.replaceTheme(id: theme.id, with: updated)
                }
            }
        }
        .alert("Delete Theme?", isPresented: $showingDeleteAlert) {
            Button("Cancel", role: .cancel) { }
            Button("Delete", role: .destructive) {
                if let id = themeToDelete {
                    settingsViewModel.removeTheme(id: id)
                }
            }
        } message: {
            if let id = themeToDelete,
               let theme = settingsViewModel.themes.first(where: { $0.id == id }) {
                Text("Are you sure you want to delete the theme \"\(theme.displayName)\"?")
            } else {
                Text("Are you sure you want to delete this theme?")
            }
        }
        .onAppear {
            selectedThemeID = settingsViewModel.activeThemeID
        }
    }
}

