# App icon

`hoardless-icon.svg` is the master (1024×1024, macOS icon grid). `icon-1024.png` is its render, and `../AppIcon.icns` is built from it.

To rebuild the `.icns` on a Mac after editing the SVG: export `icon-1024.png`, make an `AppIcon.iconset` with the standard sizes (`sips -z`), then run `iconutil -c icns AppIcon.iconset -o ../AppIcon.icns`.
