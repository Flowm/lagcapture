# Each Test Run is a folder package with versioned JSON, not a database

Each Test Run is stored as its own folder (`<id>.lagrun/`) holding the Recording (`recording.mov`) and one versioned `run.json` with metadata, Detection Settings, events, Measurements and Corrections. The library is built by scanning these folders. Folders are easy to inspect, export, import and use as test fixtures, and they avoid a schema-migration framework. With tens to hundreds of runs, the query performance a database would add does not matter.

The run ID, and therefore the folder name, is the creation time as an ISO 8601 UTC timestamp in basic format, followed by a short random suffix: `20261213T143052Z-7f3a.lagrun`. Sorting the names as plain text sorts the runs by creation time. The basic format avoids colons, which the Files app and Finder cannot show in file names. UTC keeps the order correct across time zone and daylight saving changes. The suffix keeps IDs unique when two runs start in the same second. The name never changes after creation. Titles can be edited, so they are not part of it. `run.json` still stores the full creation timestamp, and that field is authoritative.

## Considered Options

- **SwiftData for metadata and Measurements, with videos stored next to it**: rejected. It splits one run across two storage systems, makes runs hard to export or use as fixtures, and ties format changes to model migrations.
