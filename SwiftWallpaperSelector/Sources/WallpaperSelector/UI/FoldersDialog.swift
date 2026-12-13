import SwiftUI
import AppKit


struct FoldersDialog: View {
    @EnvironmentObject var settingsViewModel: SettingsViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var showingAddFolder = false
    @State private var showingEditFolder = false
    @State private var folderToEdit: String? = nil

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Folders")
                    .font(.headline)
                Spacer()
                Button(action: { showingAddFolder = true }) {
                    Image(systemName: "plus")
                }
                .buttonStyle(.borderless)
            }
            .padding()

            Divider()

            List {
                ForEach(settingsViewModel.folderPaths, id: \.self) { path in
                    HStack {
                        Text((path as NSString).lastPathComponent)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button(action: {
                            folderToEdit = path
                            showingEditFolder = true
                        }) {
                            Image(systemName: "pencil")
                        }
                        .buttonStyle(.borderless)
                        .help("Edit folder")

                        Button(action: {
                            settingsViewModel.removeFolder(path)
                        }) {
                            Image(systemName: "minus.circle")
                                .foregroundColor(.red)
                        }
                        .buttonStyle(.borderless)
                        .help("Remove folder")
                        .accessibilityLabel("Remove folder \(path)")
                    }
                    .padding(.vertical, 4)
                }
            }
            .listStyle(.plain)
            .frame(minHeight: 120, maxHeight: 320)

            Button(action: {
                dismiss()
            }) {
                Text("Done")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .padding()
        }
        .frame(width: 400)
        .sheet(isPresented: $showingAddFolder) {
            AddFolderView { path in
                settingsViewModel.addFolder(path)
            }
        }
        .sheet(isPresented: $showingEditFolder, onDismiss: { folderToEdit = nil }) {
            if let folderToEdit = folderToEdit {
                EditFolderView(
                    folderPath: folderToEdit,
                    onUpdate: { newPath in
                        settingsViewModel.replaceFolder(oldPath: folderToEdit, with: newPath)
                    }
                )
            }
        }
    }
}
