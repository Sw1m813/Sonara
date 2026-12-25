# prism_ui — Sonara glass subset

Source: [chen08209/prism_ui 0.1.3](https://github.com/chen08209/prism_ui/tree/c661c8040033daac613f12e8bedae0f4d061e69f), GPL-3.0. See LICENSE and the upstream NOTICE. Distribute the corresponding source, including these changes, with binaries under the GPL.

Modified by Sonara on 2026-12-25: retain only glass, its capture and shader. Remove Prism-specific theme factories and button helpers, use Flutter shapes and motion settings, allow the paint shader on Windows Skia and let cards sample through opacity layers and `dstIn` edge fades. Pack capture slots into rows, skip pairwise checks for single groups and downsample large frosted surfaces. The filter capability check still guards atlas band reuse. See `apps/desktop/docs/liquid-glass.md` for integration and testing.
