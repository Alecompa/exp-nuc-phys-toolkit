# Gamow — a pocket toolkit for experimental nuclear astrophysics

![Platform](https://img.shields.io/badge/platform-iOS%20%7C%20iPadOS%20%7C%20macOS%2026-blue)
![Multiplatform](https://img.shields.io/badge/also-Android%20%7C%20Linux%20%7C%20Windows-blue)
![Swift](https://img.shields.io/badge/Swift-6-orange)
![SwiftUI](https://img.shields.io/badge/UI-SwiftUI%20%2B%20Liquid%20Glass-purple)
![Tests](https://img.shields.io/badge/Swift%20tests-255%20passing-brightgreen)
![License](https://img.shields.io/badge/license-MIT-lightgrey)

Gamow is a native iPhone, iPad and Mac app for the numbers an experimental nuclear physicist needs at the
accelerator, in the counting room or in a meeting: Q values and kinematics, SRIM stopping powers through target
stacks, Gamow windows, S factors and reaction rates, beam-time estimates, detector response, calibration sources
and nuclear data, including measured cross sections from EXFOR. It works offline, keeps a notebook of saved
calculations, and has no account, tracking or ads. A Kotlin Multiplatform version with the same physics runs on
Android, Linux and Windows (see [below](#android-linux-and-windows)).

<p align="center">
  <img src="docs/screenshots/tools.png" width="200" alt="Tools home with the current setup, pinned tools and collapsible categories">
  <img src="docs/screenshots/kinematics.png" width="200" alt="Relativistic kinematics with an interactive chart">
  <img src="docs/screenshots/yield.png" width="200" alt="Yield and beam-time estimator">
  <img src="docs/screenshots/nuclide.png" width="200" alt="Nuclide page with ENSDF levels">
</p>

## Features

One reaction setup (for example `27Al(p,g)28Si` at 1400 keV) is shared by all tools, so changing the beam energy,
the residual level or the target updates every screen. Any two-body reaction can be typed (`12C(12C,a)20Ne`,
`p(7Be,g)8B`, `27Al(p,p')`, `¹⁴N(p,γ)`); star it to keep it under **My reactions**, and the last reactions stay one tap
away on the setup card. The S factor, resonances, screening potential and isotopic abundance are stored per
reaction, so switching reactions never carries one reaction's S(E) into another's rate or yield.

The **Tools** home shows the current setup, a **Pinned** row of favourite tools and the rest grouped in collapsible
categories (Reactions, Stopping & targets, Nuclear astrophysics, Run planning, Detectors & sources, Reference).
Pin or unpin a tool by swiping its row or from its context menu; long-press a pinned tile to reorder it. Tools that
do not apply to the setup are hidden from the list (Gamma Doppler when the ejectile is a particle and the residual
is left in its ground state) but stay reachable through search.

| Area | Tools |
|---|---|
| **Reactions** | Q value with AME2020 uncertainty, threshold, Q to excited states · relativistic two-body kinematics (both branches, lab ↔ c.m., recoil, Jacobian, CSV table) · Rutherford cross section and monitor counts · γ Doppler shift and broadening over the detector opening angle |
| **Stopping & targets** | SRIM-2013 stopping powers (Swift port of LunaSRIM), ranges and straggling · any composition from a formula (`Ta2N5`, `Ca(OH)2`, `TiD2`, `Ta2[17O]5`) or the SRIM compound library, gases from pressure and temperature · layer stacks with energy loss, straggling and mean energy in the target |
| **Nuclear astrophysics** | Gamow peak and window vs T₉ · S factor ↔ σ with electron screening · resonance strength ↔ thick-target yield · Nₐ⟨σv⟩ from a polynomial or tabulated S(E) plus narrow resonances (CSV import/export) · Coulomb penetrability, shift factor, Wigner limit, θ² |
| **Run planning** | Yield, count rate and beam time for a target statistical uncertainty, with background and the Currie detection limit · beam current ↔ particles/s, charge state, power on target, integrated charge |
| **Detector spectrum** | Expected spectrum for the current setup · charged-particle mode: ejectile groups and beam elastically scattered on the natural isotopes of each target element (both kinematic branches, Rutherford weights) at the detector angle, through absorber foils (SRIM stopping, straggling, kinematic spread) · γ mode: primary capture γ (exact two-body energy, recoil included) and the residual-level cascade from ENSDF branching, Doppler shifted at the γ-detector angle, emitted in flight or at rest according to the ENSDF lifetime and the recoil stopping time · beam-induced contaminants (¹⁹F(p,αγ), ¹⁵N(p,αγ), ¹¹B, ¹³C, ¹²C, ²H, ¹⁴N, ²³Na, ²⁷Al(p,γ), inelastic lines, (α,nγ)) and room background (⁴⁰K, ²⁰⁸Tl, ²¹⁴Bi), recomputed for the beam energy · custom and source lines, Gaussian photopeaks, Compton continuum, single/double escape peaks scaled with the NIST XCOM pair-production fraction, NIST foil attenuation · zoom, cursors, ROI sums, CSV export |
| **Spectrum analysis** | Import a measured spectrum (ORTEC .Spe/.Chn, text or CSV) · peak search (second-derivative filter, SNIP background) · automatic energy calibration against calibration sources, room background and the setup's in-beam lines, with residuals · peak identification including escape peaks · peak list CSV |
| **Detectors & sources** | HPGe/scintillator resolution model · weighted efficiency-curve fit to your calibration points · calibration sources: activity today with uncertainty, γ lines with expected counts, air-kerma rate · decay calculator (activity, atoms, mass, time to a fraction) · nuclides chosen from a searchable picker (calibration sources first, then common lab nuclides) |
| **Reference** | CODATA 2018 constants · unit converter (energy, T₉ ↔ kT, barns, lengths, areal density, activity, time, charge) · formula sheet |
| **Nuclides** | AME2020 masses and separation energies · NUBASE2020 half-lives, Jπ, decay modes, abundances, isomers · ENSDF levels and γ rays from the IAEA LiveChart, cached for offline use |
| **Cross sections (EXFOR)** | Measured σ and S factors for p, d, t, ³He, α and heavy-ion reactions (51 871 tables) · every reaction on a nuclide, or the data for the current setup · overlay of all measurements with error bars, S factor at c.m. energies by default (σ and lab on request), tap a point to see author, energy and value, pinch to zoom with the y axis following, Gamow window band and the rate tool's S(E) model overlaid, final-state selection, inverse-kinematics setups find the normal-kinematics data · reference, facility and link to the EXFOR entry · CSV export · a measured S(E) can feed the rate tool |
| **Level scheme** | ENSDF levels and γ transitions of any nuclide drawn to scale, with the particle thresholds and the energy reached by the beam · list view of every level |
| **Angular distributions** | 12 543 EXFOR measurements with p, d, t, ³He and α beams, including elastic scattering for ion-beam analysis · opens R33 files downloaded from IBANDL |
| **Evaluated data (ENDF/B-VIII.1)** | Charged-particle sublibraries downloaded from the NNDC on request, σ(E) of each reaction and CSV export |
| **TALYS** | Writes the input for the current reaction on every platform and reads the results; on the Mac it also runs your own TALYS ([below](#external-codes)) |
| **Open channels** | What the beam can do on every nucleus of the target, its layers and the usual contaminants: open or closed at the beam energy, threshold, neutron channels marked · evaluated (ENDF/B-VIII.1) and measured (EXFOR) cross section of any channel at that energy |
| **Planning** | Quick Monte Carlo simulation of one reaction (energy loss in the target, detector geometry, Doppler shift, resolution) · 47 targets with backings and contaminants · 34 beam-induced background reactions, checked against the beam energy, the target, the energy loss in it and the room background lines · 64 accelerator facilities with beams, energies, access and a check against the current setup |
| **Notebook** | Save any tool's inputs and results with a note; search; export as CSV, PDF or text |
| **System** | Shortcuts / Siri actions (Q value, Gamow peak, source activity, half-life) · Home and Lock Screen widget for a source's activity today |

<p align="center">
  <img src="docs/screenshots/detector.png" width="200" alt="Detector response model">
  <img src="docs/screenshots/notebook.png" width="200" alt="Notebook of saved calculations">
</p>

## Projects and interactive plots

The **Projects** tab holds one project per reaction: physics overview, run plan with the beam time of every energy
point, cross-checks (threshold, Gamow window, facility, background, statistics), runs, tasks and the texts of a
proposal. It exports a proposal draft as PDF, LaTeX or Markdown, with TODO wherever something is missing, and the whole
project as JSON. Runs store the shared setup with measured charge and elapsed time and restore it for another
calculation. Spectrum plots support
zoom/pan, energy cursors, ROI component counts and expanded views; kinematics and stopping plots have
expanded/focused views too. Calculator search is available on Tools.

The [calculation audit](docs/calculation-audit-2026-11-11.md) documents corrected target/yield behavior,
independent checks and validation limits.

## Building an experiment

**Tools → Current Setup → Edit** holds everything the tools share: the reaction (builder fields or notation such as
`10B(a,p)13C`), beam energy, the residual excitation — typed, or picked from the residual's ENSDF levels below the
available energy — and the target material, thickness, tilt and isotope abundance. The sheet warns when the
material does not contain the reaction's target element.

**Detector Spectrum** follows the exit channel. With a charged ejectile it shows the particle groups at a silicon
detector: the ejectile and the beam elastically scattered on each target element, slowed by absorber foils, with
particles that stop in a foil flagged. With a γ ray, or a residual left in an excited state, it lists the reaction's
own γ rays — the primary capture γ and the cascade of the residual level, following the ENSDF branching ratios — and
builds the HPGe or scintillator response with photopeaks, Compton continuum and single/double escape peaks. Custom
and contaminant lines, calibration-source templates, foils in front of the detector and a flat background can be
added; the spectrum exports as CSV. The screen keeps four blocks in view — the spectrum, what is in it (reaction γ
rays, contaminants, sources, each folded behind a one-line summary), the detector essentials (the rest under
**More detector settings**) and the energy window. See [the experiment-builder guide](docs/experiment-builder.md) for the
workflow, the model's assumptions and its validation.

<p align="center">
  <img src="docs/screenshots/setup.png" width="200" alt="Setup sheet with the residual-level picker open">
  <img src="docs/screenshots/spectrum-particles.png" width="200" alt="Particle spectrum for 10B(α,p)13C behind an absorber foil">
  <img src="docs/screenshots/spectrum-cascade.png" width="200" alt="γ rays of 27Al(p,γ)28Si from the ENSDF cascade">
  <img src="docs/screenshots/spectrum-gamma.png" width="200" alt="γ spectrum with photopeaks, Compton continuum and escape peaks">
</p>

## External codes

**Nuclear Data → TALYS** lists codes that are useful next to Gamow, with links and installation notes. The sandboxed
Mac app cannot start a program by itself, so TALYS is connected once from the Terminal, with the command shown on
that screen. The script `gamow-codes.sh` either links a TALYS you already have (`connect <folder>`) or downloads
and compiles it (`install <folder>`, about 11 GB with its data), and `remove` undoes the link. On iPhone and iPad the
screen gives the input file to run elsewhere and opens the result.

The facility, target and background lists were compiled from the sources cited in each entry; empty fields mean that
no source was found. Facility data change, so confirm them with the facility before writing them in a proposal.

## Install on your iPhone

You need a Mac with Xcode 26 and, for a free install, just an Apple ID.

```bash
git clone https://github.com/Alecompa/exp-nuc-phys-toolkit.git
```

```bash
open exp-nuc-phys-toolkit/Gamow.xcodeproj
```

1. Xcode ▸ Settings ▸ Accounts: add your Apple ID.
2. Select the **Gamow** and **GamowWidgets** targets ▸ Signing & Capabilities ▸ choose your team. If the bundle
   identifier is taken, change the prefix (`com.yourname.gamow`, `com.yourname.gamow.widgets`).
3. Connect the iPhone, enable Developer Mode on it, pick it as the run destination and press ⌘R.

With a free account the app has to be reinstalled every 7 days.

## Mac app

The **GamowMac** scheme builds a native macOS app from the same code: a sidebar with the setup, every tool and the
data views; ⌘O opens a spectrum (or drop `.Spe`, `.Chn` or CSV files on the window), ⌘K edits the setup,
⌘⌥↑/↓ step the beam energy; pointing at EXFOR points or spectrum channels shows their values. Select the GamowMac
scheme, choose your team under Signing & Capabilities and press ⌘R. The app is sandboxed (network for EXFOR and
ENSDF, files you open). [docs/release.md](docs/release.md) covers TestFlight, the App Store and the
Android/desktop packages.

## Android, Linux and Windows

[`multiplatform/`](multiplatform/README.md) holds a Kotlin Multiplatform / Compose Multiplatform version of the app:
one Kotlin code base builds the Android APK and desktop packages for Linux (.deb, .rpm), Windows (.msi) and macOS
(.dmg). It packages the same data files as the Swift app, and all of NucPhysKit's physics is ported.

- **Same numbers on every platform.** Six files in `Shared/reference_*.json` (about 1 600 cases, 26 000 values)
  are written and checked by the Swift `Reference*Tests` and must be reproduced by the Kotlin tests to 10⁻⁹
  relative (peak-area uncertainties to 1 %, calibration residuals to 10⁻⁸ keV). After changing the physics on both
  sides, regenerate them with `GAMOW_WRITE_REFERENCE=1 ./Tools/test.sh --filter Reference`.
- **17 screens:** setup, Q value, kinematics, EXFOR, stopping and energy loss, Gamow window, S ↔ σ, reaction rate,
  resonance strength, penetrability, yield and beam time, detector spectrum, spectrum analysis, calibration
  sources, decay, nuclides and notebook. Rutherford, Gamma Doppler, beam current, detector response, reference
  tables, experiments and settings are still missing; [`multiplatform/PLAN.md`](multiplatform/PLAN.md) plans them.
- **CI:** [`.github/workflows/multiplatform.yml`](.github/workflows/multiplatform.yml) runs the Kotlin tests and
  builds the APK, `.deb`, `.msi` and `.dmg` as downloadable artifacts.

The Android and desktop builds have not yet been tried on real Android phones, Linux or Windows machines.

## Project layout

| Path | Contents |
|---|---|
| `Packages/NucToolkit/Sources/NucPhysKit` | Physics only, no UI: masses, reactions, kinematics, `Stopping/` (SRIM-2013), `Astro/` (Coulomb functions, Gamow window, rates), `NuclearData/` (NUBASE, decay, LiveChart client, γ cascades, EXFOR index, table parser and client), `RunPlanning/` (beam, statistics, detectors, γ and particle spectra) |
| `Packages/NucToolkit/Sources/ToolkitUI` | All SwiftUI screens, shared by the iOS and Mac apps (`MacRootView` is the Mac sidebar) |
| `Packages/NucToolkit/Tests/NucPhysKitTests` | Swift Testing suite: Q values against AME2020, kinematics conservation, 24 SRIM SR-module reference cases, Coulomb functions against mpmath, Gamow peak, rate formulae, NUBASE, decay, efficiency fit, EXFOR index and tables, γ cascades, escape peaks, photon attenuation, particle spectra, in-beam γ, measured spectra; `Reference*Tests` write and check the shared reference values |
| `App/` | `@main` iOS app target and the App Intents (Shortcuts) |
| `MacApp/` | `@main` macOS app target (GamowMac), icon and sandbox entitlements |
| `Widgets/` | Widget extension |
| `multiplatform/` | Kotlin Multiplatform app for Android, Linux and Windows ([README](multiplatform/README.md), [PLAN](multiplatform/PLAN.md)) |
| `Shared/` | Reference values that the Swift and Kotlin tests must both reproduce |
| `Data/` | Source tables: AME2020, NUBASE2020, SRIM-2013 data, raw IAEA LiveChart decay data |
| `Tools/` | Converters that build the bundled data, icon generator, test scripts |
| `project.yml` | [XcodeGen](https://github.com/yonaskolb/XcodeGen) spec; run `xcodegen generate` after editing it |

## Development

Run the physics tests on the Mac (needs Xcode, not only the Command Line Tools):

```bash
./Tools/test.sh
```

Run the Kotlin tests (needs JDK 17+) against the same reference values:

```bash
cd multiplatform && ./gradlew :composeApp:desktopTest
```

Regenerate the shared reference values after an intended physics change, then make both suites pass:

```bash
GAMOW_WRITE_REFERENCE=1 ./Tools/test.sh --filter Reference
```

Regenerate the Xcode project after changing `project.yml`:

```bash
xcodegen generate
```

The bundled data are built from `Data/` by the scripts in `Tools/`, for example:

```bash
python3 -I Tools/convert_ame2020.py Data/mass_1.mas20.txt Packages/NucToolkit/Sources/NucPhysKit/Resources/ame2020.csv
```

```bash
python3 -I Tools/convert_nubase.py Data/nubase_4.mas20.txt Packages/NucToolkit/Sources/NucPhysKit/Resources/nubase2020.csv
```

```bash
python3 -I Tools/fetch_sources.py Data/LiveChart Packages/NucToolkit/Sources/NucPhysKit/Resources/calibration_sources.json --offline
```

```bash
python3 -I Tools/convert_srim.py Data/SRIM2013 Packages/NucToolkit/Sources/NucPhysKit/Resources Packages/NucToolkit/Tests/NucPhysKitTests/Resources
```

The EXFOR index lists the cross-section tables of
[IAEA-NDS/exfortables_py](https://github.com/IAEA-NDS/exfortables_py) at one pinned commit. To update it, list the
repository without downloading its data, then rebuild the index and the `bundledIndexIsPinned` test numbers:

```bash
git clone --depth 1 --filter=blob:none --no-checkout https://github.com/IAEA-NDS/exfortables_py.git /tmp/xt
git -C /tmp/xt ls-tree -r --name-only HEAD > /tmp/xt_paths.txt
git -C /tmp/xt log -1 --format='%H %cs'
python3 -I Tools/build_exfor_index.py /tmp/xt_paths.txt <commit> <date> Packages/NucToolkit/Sources/NucPhysKit/Resources/exfor_index.deflate
```

The index of angular distributions is built from the same file list (then update the counts in `RetrievedDataTests`):

```bash
python3 -I Tools/build_angular_index.py /tmp/xt_paths.txt <commit> <date> Packages/NucToolkit/Sources/NucPhysKit/Resources/exfor_angle_index.deflate
```

The network test that downloads a table from GitHub is off by default; run it with
`GAMOW_NETWORK_TESTS=1 ./Tools/test.sh`.

Planned work is tracked in [ROADMAP.md](ROADMAP.md).

## Conventions

- Energies are in keV internally; the display unit (keV or MeV) is a setting. Lab energies unless marked c.m.
- Q values come from AME2020 atomic mass excesses; uncertainties are added in quadrature (AME correlations neglected).
- Kinematics is fully relativistic and uses ion masses (atomic mass − Z·mₑ), so the kinematic and tabulated Q agree.
- Stopping powers follow SRIM-2013 as reconstructed by LunaSRIM: SR-module values for tables and ranges, energy
  loss by RK4 integration of dE/dx with TRIM's straggling model.
- Astrophysics: centre-of-mass energies, reduced masses in u, kT = 86.173 keV · T₉, S in keV b, ωγ and widths in eV,
  rates in cm³ mol⁻¹ s⁻¹ (bare, no stellar screening). Thick-target yields use the stopping per active nucleus,
  ε_eff = ε_compound / (element atom fraction × isotopic abundance).
- EXFOR: energies in keV and cross sections in barn (S factors in keV b) after conversion from the tables' units.
  σ ↔ S and lab ↔ c.m. use the entrance channel, non-relativistically, with S = σ E exp(2πη) at the c.m. energy.
  Measured data include electron screening. Values that EXFOR gives at E = 0 (extrapolated S(0)) are listed but
  not plotted.
- Run planning: thick-target yields integrate σ(E)/ε(E) over the target layer; counting times use
  t = (S + kB)/(S²u²); detection limits follow Currie. Dose rates are unshielded air kerma from NUBASE/ENSDF lines.

Results are meant for planning and teaching. Check numbers that matter for an experiment, a safety assessment or a
publication against the primary references.

## Data sources and credits

| Data | Reference | Terms |
|---|---|---|
| Atomic masses | AME2020, M. Wang et al., Chin. Phys. C 45, 030003 (2021) | Published evaluation (AMDC) |
| Half-lives, Jπ, isomers | NUBASE2020, F. G. Kondev et al., Chin. Phys. C 45, 030001 (2021) | Published evaluation (AMDC) |
| Levels, γ rays, decay radiations | ENSDF via the [IAEA LiveChart of Nuclides](https://www-nds.iaea.org/relnsd/vcharthtml/VChartHTML.html) | Public nuclear data |
| Measured cross sections | EXFOR, N. Otuka et al., Nucl. Data Sheets 120, 272 (2014), as tabulated in [IAEA-NDS/exfortables_py](https://github.com/IAEA-NDS/exfortables_py) (S. Okumura, G. Schnabel, A. Koning) | CC BY-SA 4.0 (the bundled index too) |
| Stopping powers | SRIM-2013, J. F. Ziegler, M. D. Ziegler, J. P. Biersack, NIM B 268, 1818 (2010) | **Non-commercial use only** |
| Stopping code | [LunaSRIM](https://github.com/skowrons94/LunaSRIM) by J. Skowronski, ported to Swift | MIT (`Data/SRIM2013/LunaSRIM-LICENSE`) |
| Photon foil μ/ρ | J. H. Hubbell and S. M. Seltzer, NISTIR 5632, elemental tables Z=1–92 | Public domain |
| Pair-production fraction (escape peaks) | M. J. Berger et al., [NIST XCOM](https://physics.nist.gov/PhysRefData/Xcom/html/xcom1.html) | Public domain |
| Air μ_en/ρ | J. H. Hubbell and S. M. Seltzer, NISTIR 5632 | Public domain |
| Constants | CODATA 2018 | Public domain |
| ENDF/B-VIII.1 | G. P. A. Nobre et al., Nucl. Data Sheets 210, 1 (2026), from the NNDC | Downloaded on request; cite when used |
| Error function (Kotlin app) | port of fdlibm `s_erf.c`, Sun Microsystems (1993) | Free with notice preserved ([NOTICE](NOTICE)) |

Because the SRIM data may only be used non-commercially, Gamow is and will stay free.

## License

The code is released under the [MIT License](LICENSE). The bundled data keep their own terms (see the table
above and [NOTICE](NOTICE)): in particular the SRIM-2013 data are for non-commercial use only, so builds that include them must stay free.

## Privacy

Gamow collects no data. It makes three kinds of network request: to the IAEA Nuclear Data Section for the level
scheme of the nuclide you open, to GitHub (`raw.githubusercontent.com`) for the EXFOR tables you open, and to the
National Nuclear Data Center when you download an ENDF/B library. The Android, Linux and Windows versions make only
the first two. See
[docs/privacy.md](docs/privacy.md).
