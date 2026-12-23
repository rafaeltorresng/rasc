# Install window

What people see when they open the DMG. `package_dmg` in `../common.sh` copies two files:

- `background.tiff`: the picture, at 1x and 2x.
- `DS_Store`: the window's size, the icons' places and where the picture is.

Both come from `make-window.sh`, which draws `window.html` in Chrome and writes the rest with
`window.py`. The volume must be called `Rasc`: Finder finds the picture by that name, also
when several Rasc disks are open.

`art/` holds what the picture is made of:

- *The Banks of the Oise*, Alfred Sisley, 1877/1878. National Gallery of Art, CC0.
  <https://www.nga.gov/artworks/46689-banks-oise>
- Newsreader, by Production Type. SIL Open Font License 1.1.
  <https://github.com/productiontype/Newsreader>
