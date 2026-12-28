# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), with versions numbered
`<major>.<minor>` and a two-digit minor (v1.00, v1.01 ... v1.10) to match the release folder names.

## [Unreleased]

## [1.07] - 2026-12-28

### Added
- **F1** opens Help, like the other Home apps. The Help button says so when you point at it.

## [1.06] - 2026-12-27

### Changed
- **Help** has a new look, like Download Queue Board's: buttons along the top for each topic (Getting started, Your devices and More), a big title for the page, headings in the app's colour, and lists with bullets and numbers so the steps are easier to follow. The wording is the same, just grouped into pages.

## [1.05] - 2026-12-26

### Changed
- Easier-to-see scrollbars in the light look: the scrollbar handle is darker, so it stands out from the page. The dark look is unchanged.

## [1.04] - 2026-12-26

### Added
- **Demo mode** for tests and pictures: start it with `-Demo` (or set `NETWORK_SCANNER_DEMO=1`) and it shows a made-up home network instead of scanning yours. Nothing at all is sent on the network, and your saved device names are left alone.

### Changed
- Behind the scenes only: notes in the code now explain each place where the app ignores a problem on purpose (for example when it can't read the Windows light or dark setting, it simply uses the light look). Nothing works differently.

## [1.03] - 2026-12-25

### Added
- **Clear** button beside the search box (Esc does the same).

## [1.02] - 2026-12-07

### Fixed
- The taskbar and title bar icon is sharp and full size: Windows now gets every size of the icon, not just the small one.

## [1.01] - 2026-12-01
### Changed
- **Help** has a Search section: find a device by its name, IP address or hardware address.

## [1.00] - 2026-11-21
First release.

### Added
- **Scan of the home network**: a ping to every address at once, each device's network name, and
  Windows' neighbour table for hardware addresses and devices that don't answer pings (Quiet).
- **Names you give devices**, kept by hardware address; phones and tablets with a private Wi-Fi
  address are pointed out; the router and this PC are named.
- **New devices marked** from the second scan on; Seen says since when each device is known.
- Network line with this PC's address, the router and the Wi-Fi name, signal and band.
- Open in browser, Copy IP, Forget, search, light, dark and auto looks, Help and an About box.
  Listed in the Home Launcher's Utilities tab.
