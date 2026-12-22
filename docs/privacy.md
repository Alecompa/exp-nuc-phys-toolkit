# Gamow — Privacy Policy

_Last updated: 22 December 2026_

Gamow is a calculator and reference app for nuclear physics. It is designed to collect nothing. This policy covers
the iPhone, iPad and Mac apps and the Android, Linux and Windows versions built from `multiplatform/`.

- **No data collection.** Gamow has no account, no analytics, no advertising, no tracking and no third-party SDKs.
- **On-device storage.** Your inputs, saved sources and notebook entries are stored only on your device: UserDefaults and SwiftData on iPhone, iPad and Mac; SharedPreferences on Android; Java preferences and a cache folder in your home directory on Linux, Windows and macOS desktop builds. They are included in your device backups like the data of any other app and are deleted when you delete the app (on desktop systems, the cache folder may need to be removed by hand).
- **Network access.** Gamow contacts three servers, and only for data you open:
  - the IAEA Nuclear Data Section (`nds.iaea.org`), to download level and γ-ray data for the nuclide you open. The request contains the nuclide name (for example `28si`) and a generic app identifier, nothing about you. You can switch automatic loading off in Settings (iPhone, iPad and Mac).
  - GitHub (`raw.githubusercontent.com`), to download the EXFOR cross-section and angular-distribution tables you open. The request contains the table's file name (target, reaction, first author, EXFOR entry) and a generic app identifier, nothing about you. Downloaded tables are cached on the device; on iPhone, iPad and Mac, Settings shows their size and can delete them.
  - the National Nuclear Data Center (`www.nndc.bnl.gov`), only when you press the download button in Evaluated Data (iPhone, iPad and Mac), to fetch one ENDF/B-VIII.1 sublibrary. The request contains the library's file name and a generic app identifier.

  The IAEA's, GitHub's and the NNDC's own privacy terms apply to their servers. Links to web pages (EXFOR entries, IBANDL, facilities, references) open in your browser.
- **Sharing.** Files and text leave the device only when you export them through the system share sheet or a save dialog. The apps read only the files you open or drop on their window.
- **TALYS (Mac, optional).** If you run the set-up script yourself, Gamow can start your installed TALYS through one helper script. It passes the calculation input to it and reads the result; nothing leaves the computer.
- **Widgets and Shortcuts** (iPhone and iPad) run on your device with the values you enter in them.

For questions, contact the developer through the App Store listing.

For App Store Connect: _Data Not Collected_ is the correct privacy label (iOS and macOS).
