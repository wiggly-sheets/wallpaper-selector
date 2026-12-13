# Wallpaper Selector — design plan

## Archetype

Menu bar extra with panels, plus a main window and a Settings window.
The app is an accessory app (`LSUIElement` behaviour via
`setActivationPolicy(.accessory)` on macOS 13+): none of its windows open
at launch. The user reaches every surface from the menu bar item.

## Surfaces

| Surface | Host | Size source |
| --- | --- | --- |
| Menu bar menu | `MenuBarController` / `MenuBarMenu` (NSMenu) | System |
| Preview popover | `TrayPopoverWindowController` (borderless window, glass on macOS 26+, `NSVisualEffectView` popover material before it) | 360 pt wide, height of content, capped to the visible screen |
| Main window | `MenuBarHost.showMainWindow` (NSWindow, SwiftUI toolbar) | Min 920×640 |
| Settings window | `MenuBarHost.showFallbackSettingsWindow` (NSWindow) — a SwiftUI Settings scene does not open in an accessory app, so the app hosts the window itself | Min 760×560 |
| Sheets | Rotation, Appearance, Folders, Themes, Browse, Add/Edit folder and theme | Width fixed per sheet, height fits content |

## Information architecture

- **Menu bar menu** — status line (active theme or "All Folders"),
  failures at the top when present, Open Main Window, Preview
  Wallpapers, Start/Stop Rotation, Shuffle / Next / Previous, Recent
  Wallpapers (only with history), Rotate submenu (interval and
  on-interval action), Theme submenu, All Spaces, Match System
  Appearance, Settings…, Quit. Items carry no icons: a group shows
  icons on all items or on none, and text alone keeps the group calm.
- **Preview popover** — folder title, All/Recent segmented control,
  Settings and main-window buttons; theme menu with previous/shuffle/
  next theme; previous/shuffle/next wallpaper; thumbnail grid (the one
  scrolling area); rotation interval menu, All Spaces switch, and the
  error line. Tiles take a right-click menu (Set as Wallpaper, Reveal
  in Finder, Share) and drag out to the Finder.
- **Main window** — a slim header (folder or theme title, image count,
  theme menu, All Spaces switch) above a real toolbar in three groups:
  navigation (previous/shuffle/next), automatic (Rotation…, Appearance…,
  Folders…, Themes…, Browse online wallpapers), primary action
  (Settings). The All Spaces switch stays in the header, never in the
  toolbar. A search field in the toolbar filters tiles by file name;
  the count line then reads "N of M images". Tiles take the same
  right-click menu and drag-out as the popover tiles.
- **Settings** — sidebar panes: General, Appearance, Spaces,
  Shortcuts, Folders, Sources, Themes, Rotation.

## Command map

| Keys | Action |
| --- | --- |
| Command-, | Settings (main window toolbar, menu bar menu) |
| Command-0 | All Folders theme (theme menu) |
| Return | Default action in sheets (OK, Add, Update, Apply) |
| Escape | Cancel/close the sheet or window |
| Configurable global hotkeys | Show main window, show preview, show menu (recorded in Settings → Shortcuts; shown in the menu bar menu, which is the one place shortcuts are written out) |

There are no other app-wide shortcuts. Previous/shuffle/next have no
keys; their toolbar and tray buttons carry help text and accessibility
labels instead.

## Empty states

- **No folders (main window)** — folder symbol, "Choose wallpaper
  folders", one prominent Choose Folders button.
- **Theme with no images (main window)** — photo symbol, "This theme
  has no images", prominent Edit Theme button. A search with no
  matches shows instead: magnifying glass, "No wallpapers match
  \u{201C}…\u{201D}", Clear Search button.
- **No wallpapers / no recent wallpapers (popover)** — one secondary
  caption line in the grid area.
- **Browse sheet** — instructional message when no source is checked,
  a loading indicator, then "No wallpapers found. Try Refresh."

## Feeling

Quick and confident: the menu bar menu and the popover answer in one
click, the main window is a grid you scan, and every surface opens with
nothing focused and nothing disabled without a reason on screen.

## Known deviations

- `.noInitialFocus()` and `.fitsContent()` do not exist in the
  macOS 27.2 SDK this app builds against (checked in the SwiftUI
  swiftinterface), so no wrapper pretends to apply them. Sheet height
  fits content by construction instead: fixed heights were removed and
  lists carry a height cap so they scroll rather than grow.
- The Browse sheet and the Space wallpaper popover size to their
  content: fixed width, and the scrolling grid carries a height cap
  (560 / 420 pt) with a floor so an empty state does not collapse.
- The Settings window keeps its 760 pt minimum. The detail column
  alone is 520 pt; the rest is the sidebar the hosted window needs.
- The popover has one scrolling body. The window height is capped at
  600 pt (`TrayPopoverWindowController.preferredMaximumHeight`) and by
  the display; past that, the body scrolls. The scroll-view root is
  load-bearing: it lets the window clamp below the content's ideal
  height on a short display, which a plain stack would not.
- Badges that sit on the accent color draw their glyph in
  `Color.onAccent`, which follows the accent's luminance, so a light
  accent never takes a white glyph (or the reverse). The threshold is
  tuned so all eight system accent choices pair correctly.
- The main window's toolbar and search field rely on
  `NSHostingController` toolbar bridging (its default
  `sceneBridgingOptions` is `.all`). That is confirmed against the
  framework documentation, not on a macOS 13 machine; smoke-test the
  toolbar on Ventura before release.
