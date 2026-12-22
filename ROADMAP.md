# Gamow — roadmap

Gamow is an iOS, iPadOS and macOS toolkit for experimental nuclear (astro)physicists, with a Kotlin Multiplatform
version for Android, Linux and Windows. This file is the single place where planned work is tracked: tick items as
they land, and note decisions that are not obvious from the code. Work on the Kotlin app towards parity with the
Swift app is tracked in [multiplatform/PLAN.md](multiplatform/PLAN.md).

Status: `[x]` done · `[~]` in progress · `[ ]` planned

## Overview

| Milestone | Scope | Status |
|---|---|---|
| 1 | Core: masses, Q values, relativistic kinematics, app shell | ✅ done (accessibility pass and device testing open) |
| 2 | Stopping powers and targets (LunaSRIM port, compounds, layer stacks) | ✅ done (CAB correction, exit-path loss, target profiles open) |
| 3 | Nuclear astrophysics (Gamow window, S factor, resonances, rates, penetrabilities) | ✅ done (broad resonances, rate uncertainties, stellar screening open) |
| 4 | Run planning, detectors, sources | ✅ done |
| 5 | Data and productivity (NUBASE, ENSDF, notebook, exports, reference, Shortcuts, widget) | ✅ done (iCloud open) |
| 5b | Experimental and evaluated reaction data (EXFOR, level-scheme diagram, rate evaluations) | 🚧 EXFOR done |
| 5c | Other platforms: native Mac app, Kotlin Multiplatform app for Android, Linux and Windows | 🚧 Mac done; Android/desktop physics ported, screens partly |
| 5d | Workbench: projects, planning lists, simulation, external codes | 🚧 on iOS and Mac; not in the Kotlin app |
| 6 | Release: first TestFlight / App Store version | ⏳ next |
| 7 | Ideas for later | 💡 open |

## Milestone 1 — Core (Q-value + kinematics)

- [x] `NucPhysKit` Swift package, independent of UI, tested on macOS
- [x] AME2020 atomic mass table bundled (`Data/mass_1.mas20.txt` → `ame2020.csv` via `Tools/convert_ame2020.py`)
- [x] Nuclide / reaction notation parser (`12C(p,g)13N`, `3He(a,g)`, `d(p,g)`, residual inferred)
- [x] Q-value with uncertainty, threshold (relativistic), Q to an excited final state
- [x] Relativistic two-body kinematics: both solutions, lab↔CM, recoil, Jacobian, max angle, photon (Doppler) ejectile
- [x] Compound-nucleus excitation energy for capture reactions
- [x] SwiftUI app shell: tabs (Tools, Nuclides, Settings), shared reaction setup
- [x] Q-value screen, kinematics screen with interactive chart
- [x] Xcode project via XcodeGen; builds against the iOS 27.2 SDK with no warnings
- [x] Run on the iOS Simulator and polish the design from screenshots (light + dark; normal and inverse kinematics)
- [ ] Accessibility pass: Dynamic Type up to AX5, VoiceOver on chart and angle control, Reduce Transparency / Increase Contrast
- [ ] Test on a physical device (launch time, haptics, keyboard); the simulator debug build lags 1–3 s
- [x] App icon v1 (`Tools/make_icon.swift`, light + dark); revisit with Icon Composer layers

## Milestone 2 — Stopping power & targets (LunaSRIM port)

Source: <https://github.com/skowrons94/LunaSRIM> (MIT code; SRIM data files under
Ziegler's non-commercial terms → app stays free / non-commercial, credit SRIM).

- [x] Port `stopping.py` (electronic + nuclear stopping, SCOEF03/SNUC03) to Swift (`NucPhysKit/Stopping`)
- [x] Compound targets (Bragg additivity, user-set Bragg correction, the 356-entry `Compound.dat` library), gas targets
- [x] Arbitrary compositions: chemical-formula parser (`Ta2N3`, `Ca(OH)2`, `CuSO4·5H2O`, `Ti0.5Al0.5N`, `TiD2`, `Ta2[17O]5`), per-element stoichiometry editor, dictionary density lookup
- [ ] SRIM's core-and-bond (CAB) correction derived from the `Compound.dat` bond lines. Blocked: the core and bond stopping contributions live inside SRIM's executables, not its data files, and LunaSRIM does not reconstruct them; needs the Ziegler–Manoyan (NIM B 35, 215 (1988)) tables
- [x] Energy loss through a single layer (RK4), energy straggling (TRIM model + Bohr), tilted layers
- [x] Layer stacks (windows/dead layers in front, backing behind), per-layer energies, energy spread carried from layer to layer, stack chart
- [x] Range and range straggling (SR module moment integration)
- [x] Validate against LunaSRIM's 24 SR reference cases (`tests/reference_sr`), plus its energy-loss table
- [x] Target converters: thickness ↔ µg/cm² ↔ 10¹⁵ atoms/cm², stoichiometry, density
- [x] Gas pressure + temperature (+ atoms per molecule) → density; the cell length is the layer thickness → areal density
- [x] Effective energy in a target (path-averaged), E_cm and compound Eₓ, "use as beam energy"
- [x] Feed the mean energy in the target layer into the kinematics and Q-value screens (switch)
- [x] Stopping-power (log–log, electronic/nuclear) and energy-vs-depth (±σ band) charts
- [x] Stopping-power and range table export (CSV, share sheet)
- [ ] Ejectile energy loss on the way out of the target (exit path at the detector angle)
- [ ] Target profile from a thick-target yield step (resonance scan → thickness)

## Milestone 3 — Nuclear astrophysics tools

- [x] Gamow peak & window vs T₉ (integrand + band charts, stellar-site presets); Sommerfeld parameter; Coulomb barrier
- [x] Coulomb penetrability and shift factor P_ℓ, S_ℓ (F, G by inward RK4 from WKB waves; matches mpmath to ~1e-5 in ln P, deep under the barrier)
- [x] S-factor ↔ cross section, with the electron-screening enhancement exp(πηU_e/E)
- [x] Narrow resonance: thick-target yield ↔ ωγ (ε_eff per active nucleus from the SRIM target and isotopic abundance); ωγ from J, j₁, j₂ and widths; rate contribution
- [x] Rate N_A⟨σv⟩ vs T₉: numerical integration of a polynomial or tabulated S(E) (paste or import CSV/text) plus narrow resonances; rate chart, table and CSV export
- [x] Wigner limit, single-particle width, Γ ↔ γ² ↔ θ² at a channel radius (r₀ or fixed), entrance or exit channel
- [x] Rutherford cross section (lab & CM, both solutions for heavy projectiles) and monitor counts per µC from the target layer
- [ ] Broad resonances (Breit–Wigner with energy-dependent widths) in the rate integral
- [ ] Rate uncertainties (Monte Carlo over S and ωγ, lognormal), REACLIB fit of the rate
- [ ] Stellar screening (weak/intermediate) and the stellar enhancement factor

## Milestone 4 — Run planning, detectors, sources ✓

- [x] Yield / count rate / beam-time estimator (S factor over the target, σ or resonance; efficiency, current, background, Currie limit)
- [x] Beam units: µA ↔ pps for a charge state; integrated charge → particles; power density
- [x] Gamma Doppler shift & broadening for finite detector opening angle
- [x] Calibration-source activity today (certificate date, NUBASE half-life, uncertainty incl. half-life)
- [x] Decay calculator; air-kerma rate at a distance (NIST μ_en/ρ)
- [x] HPGe/scintillator resolution model; weighted ln–ln polynomial efficiency fit
- [ ] Later: true-coincidence summing, efficiency transfer between geometries, H*(10) instead of air kerma

## Milestone 5 — Data & productivity ✓

- [x] NUBASE2020: half-lives, spins/parities, decay modes, abundances, isomers in the Nuclides tab
- [x] Levels and gamma lines from IAEA LiveChart API (online, cached 30 days, offline fallback, CSV export)
- [x] Notebook tab: saved calculations (SwiftData) from every tool, notes, search, CSV/PDF/text export
- [x] Kinematics table export (CSV), copy values (touch and hold any result)
- [x] Unit converter, constants reference, formula sheet
- [x] Shortcuts (Q value, Gamow peak, source activity, half-life); source-activity widget (Home and Lock Screen)
- [x] Release basics: automatic signing, export-compliance key, About/licences/privacy screens, docs/release.md
- [x] iPad and iPhone Duo layouts; native Mac app (milestone 5c)
- [ ] iCloud: moved to milestone 7

## Milestone 5b — Reaction data

EXFOR comes from the tables the IAEA publishes as [IAEA-NDS/exfortables_py](https://github.com/IAEA-NDS/exfortables_py)
(the data behind the IAEA Data Explorer). Decisions:

- **Index bundled, tables on demand.** The app bundles only the list of tables (345 kB compressed, 51 871 tables:
  p, d, t, ³He, α and heavy-ion cross sections on isotopic targets) and downloads a table from
  `raw.githubusercontent.com` when its reaction is opened. Bundling the data would cost hundreds of MB.
- **GitHub, not the IAEA API.** In November 2026 the IAEA EXFOR services (`nds.iaea.org/dataexplorer/api`,
  `nds.iaea.org/exfor/...`) answer scripted clients with a Cloudflare challenge (HTTP 403), which an app cannot
  pass. The GitHub mirror has no challenge. If the IAEA opens its API to apps, it can replace GitHub later.
- **Pinned commit.** exfortables_py warns that its directory layout may change; the index and every table URL use
  commit `f9c2d73` (2026-09-11), so links cannot break, and cached tables never go stale. Rebuild with
  `Tools/build_exfor_index.py` (see README).
- **Evaluated charged-particle data are downloaded, not bundled** (December 2026; first left out, then requested).
  They serve to explore and compare, not for astrophysics: the ENDF/B-VIII.1 proton sublibrary has 49 targets from the LANL
  1996–97 evaluations, with only elastic and one lumped nonelastic cross section (no (p,γ) or (p,α)) and a
  >1 MeV application range; the α sublibrary has 5 targets. For astrophysics, rate evaluations are the useful ones.

- [x] Bundled index of exfortables_py, file-name grammar checked on all 73 512 charged-particle and heavy-ion tables
- [x] Table parser (σ in b/mb/µb/nb, S in b·eV/keV/MeV, lab or c.m., DATA-MAX and DATA-APRX, NAN rows, S(0) at E = 0)
- [x] Download client with on-disk cache (pinned commit, never expires), clearable in Settings
- [x] Nuclide page: reaction channels on the nuclide as target; channel explorer with overlay chart, σ ↔ S,
      lab ↔ c.m., final-state filter, per-table visibility, CSV export; table page with reference and EXFOR link
- [x] EXFOR tool for the current reaction setup; a table can become the S(E) table of the rate tool
- [x] Angular distributions (`angle/`) from the same repository: 12 543 measurements; double-differential spectra
      (`energy/angle/`) left out
- [x] IBANDL: its site answers scripts with a Cloudflare challenge, so the app links to it and opens the R33 files
      the user downloads
- [x] ENDF/B-VIII.1 charged-particle sublibraries from the NNDC (MF3 cross sections; files that need resonance
      reconstruction are flagged)
- [ ] Natural-element targets (`Al-0`) of the cross-section tables
- [ ] Ask the IAEA NDS whether their Data Explorer API can be opened to a non-commercial app
- [x] Drawn level-scheme diagram (levels by energy, γ arrows weighted by intensity) from the cached ENSDF data
- [ ] Rate evaluations (STARLIB rates with uncertainty factors for light targets, licence to be checked)
- [ ] Device test of the EXFOR screens (simulator unavailable on the development Mac at the time of writing)

## Milestone 5d — Workbench

- [x] Projects with run plan, beam time, cross-checks and proposal draft (PDF, Markdown, JSON)
- [x] Quick Monte Carlo of one reaction, checked against solid angles, two-body kinematics and the yield tool
- [x] Facility, target and beam-induced-background lists with a source for each entry (`facilities.json`,
      `targets.json`, `beam_backgrounds.json`)
- [x] TALYS: input writer and reader everywhere; run from the Mac app through a helper script the user installs
      (`gamow-codes.sh`), because a sandboxed app may not start other programs
- [ ] Composition of the implanted targets with their host (nine entries name only the implanted isotope)
- [ ] Facility entries with weak or missing sources (access unknown for 27)
- [ ] The new tools in the Kotlin app (it received only the bug fixes)
- [x] Open channels on the target, layers and contaminants, with ENDF and EXFOR cross sections; overlaps of background
      and room lines with the γ rays of the reaction; a level of the compound nucleus as resonance in the yield;
      smallest measurable S, σ or ωγ; beam time available; proposal in LaTeX
- [ ] Beam-induced background as a count rate, from the contaminant's amount and the EXFOR or ENDF cross section
- [ ] Yield of a resonance of finite width, and the thick-target scan curve
- [ ] Peak labels and a logarithmic scale in the simulated spectrum; counts in a region of a measured spectrum
- [ ] Activation: activity of the residual during and after the irradiation
- [ ] Logged runs against the plan: charge and counts collected, time left; a figure in the proposal
- [ ] γ-ray energy of Yield & Beam Time at the effective energy, as in the projects (efficiency differs by 1.8 % for a
      4 µm carbon target, 0.1 % for 100 nm)
- [ ] Coulomb functions at extreme η (¹⁶O+²⁰⁸Pb at 1 eV takes 12 s)

## Milestone 5c — Other platforms

- [x] Native macOS app (**GamowMac** scheme, `MacApp/`) from the shared SwiftUI code: sidebar with the setup, every
      tool and the data views; ⌘O / drag and drop of spectra, ⌘K edits the setup, ⌘⌥↑/↓ step the beam energy;
      hover read-outs on EXFOR points and spectrum channels; sandboxed (network, user-selected files)
- [x] Kotlin Multiplatform / Compose Multiplatform app (`multiplatform/`): Android APK and Linux, Windows and macOS
      desktop packages, packaging the Swift package's data files
- [x] All NucPhysKit physics ported to Kotlin and checked against six shared reference files
      (`Shared/reference_*.json`, ~1 600 cases, 10⁻⁹ relative)
- [x] 17 Kotlin screens (setup, Q value, kinematics, EXFOR, stopping, Gamow window, S ↔ σ, rate, resonance
      strength, penetrability, yield, detector spectrum, spectrum analysis, sources, decay, nuclides, notebook)
- [x] GitHub workflow running the Kotlin tests and building the APK, `.deb`, `.msi` and `.dmg`
- [x] Simpler iOS/Mac interface: searchable nuclide picker; Detector Spectrum in four blocks with folded
      sections; folded target details in Yield, plot options in EXFOR
- [ ] Kotlin parity: missing tools, deeper features, experiments and settings (see `multiplatform/PLAN.md`)
- [ ] Test the APK on Android phones and the installers on Linux and Windows; release APK signing
- [ ] Report EXFOR table O2597-002 (¹²C(p,γ), energies stored in MeV instead of keV) to the IAEA NDS

## Milestone 6 — First public release

- [ ] Test on physical iPhones and iPads: launch time, memory, haptics, keyboard, widget refresh
- [ ] Accessibility pass (Dynamic Type to AX5, VoiceOver for charts and controls, Reduce Transparency / Increase Contrast)
- [ ] iPad: every tool in the sidebar layout at all window sizes; keyboard shortcuts for the common tools
- [ ] Localisation of units and number formats (decimal comma) checked in all inputs
- [ ] App Store assets: screenshots (6.9" iPhone, 13" iPad, Mac), description, privacy URL, support page
- [ ] TestFlight beta with colleagues; collect feedback in GitHub issues

## Milestone 7 — Ideas for later

### Reactions and targets

- [ ] Ejectile energy loss on the way out of the target and through detector dead layers
- [ ] Target profile and thickness from a resonance scan (thick-target yield step fit)
- [ ] Target degradation from accumulated charge (yield vs charge)
- [ ] Angular distributions: Legendre sums, attenuation coefficients Q_k for a finite detector

### Astrophysics

- [ ] Broad resonances (Breit–Wigner with energy-dependent widths) and interference in the rate integral
- [ ] Rate uncertainties by Monte Carlo (lognormal), REACLIB 7-parameter fit and export
- [ ] Stellar screening and stellar enhancement factor; inverse rates by detailed balance
- [x] Import S-factor data from EXFOR for comparison plots (milestone 5b)
- [x] EXFOR explorer: S factor at c.m. energies by default, tap-to-identify points, pinch zoom with y auto-fit,
      Gamow window band, S(E) model overlay, inverse-kinematics lookup (p(⁷Be,γ) finds ⁷Be(p,γ))
- [x] S(E), resonances, U_e and isotopic abundance stored per reaction; placeholder S(E) flagged in Rate and Yield
- [x] Recent and saved reactions ("My reactions") in the setup sheet and on the Tools home card

### Detectors and data

- [x] In-beam γ energies with recoil and Doppler shift at a γ-detector angle; lifetime-dependent emission in flight
      (Doppler box) vs at rest; library of beam-induced contaminants (¹⁹F(p,αγ), ¹⁵N(p,αγ), ¹¹B/¹³C/¹²C/²H/¹⁴N/²³Na/²⁷Al(p,γ),
      inelastic lines, (α,nγ)) and room background (⁴⁰K, ²⁰⁸Tl, ²¹⁴Bi, 511 keV), recomputed for the beam energy
- [x] Elastic peaks from natural isotopes (NUBASE abundances), both kinematic branches, Rutherford weights
- [ ] Particle spectrum: all open ejectile groups (α₀, α₁, …) from the residual's ENSDF levels; target depth and
      backing (RBS-like plateaus); kinematic spread carried through foils
- [ ] Energy-dependent Compton/peak ratio (from a peak-to-total curve)

- [ ] True-coincidence summing corrections from the decay scheme and peak/total efficiency
- [ ] Efficiency transfer between source geometries; H*(10) dose rates and simple shielding
- [x] Spectrum analysis: import ORTEC .Spe/.Chn or text/CSV, second-derivative peak search with SNIP background,
      automatic energy calibration against source, room-background and in-beam lines (pair voting + weighted
      least squares), peak identification including escape peaks, peak CSV export
- [ ] Photo of a spectrum (DAQ screen or printout): axis picking and trace extraction feeding the same peak search
- [ ] Proper peak fits (Gaussian + step + linear background, multiplets) instead of moment estimates
- [ ] Measured-spectrum overlay on the simulated spectrum; efficiency points straight from source peak areas
- [ ] Notebook in iCloud (CloudKit) and a widget listing the user's saved sources (needs an App Group)
- [x] Native macOS version (milestone 5c)

## Design principles (from Apple HIG + apple-design skills)

- Liquid Glass only in the functional layer (tab bar, toolbars, floating controls); never on cards/rows.
- System text styles + Dynamic Type; monospaced/rounded digits for results; verify at AX5.
- At most one tinted (prominent) action per view; brand colour lives in the content layer.
- Springs: critically damped by default; numeric content transitions for changing values.
- Haptics only on meaningful events (preset chosen, value snapped), never continuous.
- Reduce Motion / Reduce Transparency / Increase Contrast must all look right.
