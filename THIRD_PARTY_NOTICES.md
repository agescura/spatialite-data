# Third-Party Notices

The MIT license in `LICENSE` covers the Swift code of this package. The binary
`SpatiaGIS.xcframework`, attached to the GitHub releases and built by
`Scripts/build-native.sh`, and the file
`Sources/SpatiaLiteData/Resources/proj.db` bundle third-party components that
keep their own licenses.

| Component | Version | License | Source |
| --------- | ------- | ------- | ------ |
| SpatiaLite | 5.1.0, modified as explained below | MPL 1.1, GPL 2.0 or later, or LGPL 2.1 or later (tri-license) | https://www.gaia-gis.it/fossil/libspatialite |
| GEOS | 3.15.1 | LGPL 2.1 | https://libgeos.org |
| PROJ | 9.9.1 | MIT | https://proj.org |
| `proj.db` (PROJ database) | PROJ 9.9.1, layout 1.7, EPSG v13.108 | PROJ license (MIT); contains EPSG, ESRI, IGNF and NKG data under their own terms | https://proj.org |
| SQLite | provided by the operating system | Public domain | https://www.sqlite.org |

`proj.db` is the database that the build of PROJ 9.9.1 generates. `Scripts/build-native.sh`
leaves it in `.build/native/<slice>/<architecture>/install/share/proj/proj.db`.

`Scripts/build-native.sh` modifies SpatiaLite, whose Original Code is by Alessandro
Furieri, before it builds it. The patches in `Scripts` have all the changes, under the same
licenses as SpatiaLite. `Scripts/spatialite-routing-cursors.patch`:

- 2026-12-25, `src/spatialite/virtualrouting.c`: the solution of a query of a
  `VirtualRouting` table belongs to its cursor and not to the table, so that one
  SQL statement can have two of them.
- 2026-12-25, the same file: a search without a valid cost, as `Cost <= NULL`,
  does not use the cost of the search before.

`Scripts/spatialite-measures.patch`:

- 2026-12-25, `src/gaiageo/gg_relations.c`: the lines that
  `ST_SimplifyPreserveTopology` gives keep their measures, which were 0.
- 2026-12-25, `src/gaiageo/gg_relations_ext.c`: so do the results of
  `ST_Line_Substring` and `ST_Line_Interpolate_Point`.

`Scripts/spatialite-transformations.patch`:

- 2026-12-25, `src/connection_cache/alloc_cache.c` and
  `src/headers/spatialite_private.h`: a connection remembers the last eight
  transformations of PROJ, and not only the last one.
- 2026-12-25, `src/gaiageo/gg_transform.c`: it forgets them when the `proj.db`
  changes.

`Scripts/spatialite-reference-systems.patch`:

- 2026-12-25, `src/spatialite/spatialite.c`: `ST_Transform`, `ST_Distance`,
  `ST_Length` and `ST_Perimeter` look for a reference system in the database only
  once in each statement, and not in every row.

The library of the releases before 0.6.3 does not have the changes of the first
patch, the one of the releases before 0.6.4 does not have the ones of the second,
and the one of the releases before 0.7.0 does not have the ones of the other two.

GEOS is licensed under the LGPL and is linked statically into
`libSpatiaGISCore.a`. Check that this satisfies the terms of the licenses
before distributing an application that includes it.
