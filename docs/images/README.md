# README images

| File | Shows | Painting |
| --- | --- | --- |
| `hero-light.gif`, `hero-dark.gif` | The hero of [rasc.app](https://rasc.app), as a 12.5-second loop | |
| `dictate.jpg` | The Dictate capsule | Claude Monet, [La Corniche near Monaco](https://www.rijksmuseum.nl/en/collection/object/La-Corniche-near-Monaco--f66e7df764f1dd1ad1bae6533dc9faa8), 1884 |
| `meeting.jpg` | A saved meeting, in Moments | Nicolas Poussin, [Landscape with a Calm](https://www.getty.edu/art/collection/object/107VSC), c. 1650–1651 |
| `scratchpad.jpg` | The Scratchpad | Claude Monet, [The Bridge at Argenteuil](https://www.nga.gov/artworks/61374-bridge-argenteuil), 1874 |
| `home.jpg` | Home | Thomas Moran, [The Juniata, Evening](https://www.nga.gov/artworks/153202-juniata-evening), 1864 |
| `refine.jpg` | A Refine preview | Alfred Sisley, [The Banks of the Oise](https://www.nga.gov/artworks/46689-banks-oise), 1877/1878 |

The paintings are in the public domain or CC0. The surfaces are the app's own, drawn by a Debug
build with invented names and sentences. The Refine suggestion is a fixture, not model output.

To make them again after the interface changes, from the repository root:

```sh
.derivedData/Rasc/Build/Products/Debug/Rasc.app/Contents/MacOS/Rasc --ui-gallery /tmp/rasc-surfaces readme
swift Scripts/assets/readme-images.swift /tmp/rasc-surfaces <rasc-web>/src/page/editorial-evolution/art docs/images
```

The hero comes from the site's own code: `node scripts/export-readme-hero.mjs <output dir>` in `rasc-web`.
