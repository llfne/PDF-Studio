# MarginIsle PDF core

Both archives link qpdf 12.4.3 and IJG JPEG 9f statically for arm64, targeting iOS 16. The headers are shared with macOS under the repository’s Vendor/include/qpdf. Run `bash Mobile/Vendor/PDFCore/rebuild.sh` to rebuild the device and simulator libraries using the pinned source distributions. The device archive is never linked to the simulator app or vice versa.

This software is based in part on the work of the Independent JPEG Group. See the [bundled notices](../../Studio/PDFCore-LICENSE.txt). qpdf is provided under Apache 2.0.
