# Third-Party Notices

The MIT license in `LICENSE` covers the Swift code of this package. The binary
`SpatiaGIS.xcframework`, attached to the GitHub releases and built by
`Scripts/build-native.sh`, and the file
`Sources/SpatiaLiteData/Resources/proj.db` bundle third-party components that
keep their own licenses.

| Component | Version | License | Source |
| --------- | ------- | ------- | ------ |
| SpatiaLite | 5.1.0 | MPL 1.1, GPL 2.0 or later, or LGPL 2.1 or later (tri-license) | https://www.gaia-gis.it/fossil/libspatialite |
| GEOS | 3.15.1 | LGPL 2.1 | https://libgeos.org |
| PROJ | 9.9.1 | MIT | https://proj.org |
| `proj.db` (PROJ database) | PROJ 9.9.1, layout 1.7, EPSG v13.108 | PROJ license (MIT); contains EPSG, ESRI, IGNF and NKG data under their own terms | https://proj.org |
| SQLite | provided by the operating system | Public domain | https://www.sqlite.org |

`proj.db` is the database that the build of PROJ 9.9.1 generates. `Scripts/build-native.sh`
leaves it in `.build/native/<slice>/<architecture>/install/share/proj/proj.db`.

GEOS is licensed under the LGPL and is linked statically into
`libSpatiaGISCore.a`. Check that this satisfies the terms of the licenses
before distributing an application that includes it.
