# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), with versions numbered
`<major>.<minor>` and a two-digit minor (v1.00, v1.01 ... v1.10) to match the release folder names.

## [Unreleased]

## [1.02] - 2026-12-27

### Changed
- **Help** has a new look, like Download Queue Board's: buttons along the top for each topic (Getting started, Your cards and More), a big title for the page, headings in the app's colour, and lists with bullets and numbers so the steps are easier to follow. The wording is the same, just grouped into pages.

## [1.01] - 2026-12-26

### Changed
- Tidy-up behind the scenes: the places where the app quietly carries on after a harmless hiccup (for example a picture that isn't really a picture) are now explained in the code. Nothing changes in how the app works.
- Easier-to-see scrollbars in the light look: the scrollbar handle is now a darker shade, so it stands out from the window behind it. The dark look is unchanged.

## [1.00] - 2026-12-14
First release.

### Added
- Finds the graphics cards in the PC and the driver each one has.
- Nvidia cards: looks up the newest driver in Nvidia's own driver list and says whether it's newer, with Nvidia's version number beside Windows' one.
- Download it and What's new buttons (open in the browser); Don't remind me about a version.
- Intel and AMD cards: shows the installed version and opens the right driver page.
- Check when Windows starts: checks quietly and only opens when there's a newer driver.
- Light/Dark/same as Windows, Help (F1), Check now (F5); Slate colour.
