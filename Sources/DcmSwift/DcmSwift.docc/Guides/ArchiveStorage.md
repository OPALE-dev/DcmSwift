# Archive Storage

Keep an archive's index and instances in the database and storage of your
choice, without DcmSwift depending on any driver.

## Overview

The archive services (storage, Query/Retrieve, Storage Commitment, Modality
Worklist, Modality Performed Procedure Step, and DICOMweb) are built on two
protocols:

| Protocol | Holds | Provided |
| --- | --- | --- |
| ``DICOMArchiveIndex`` | Documents in collections: instances (indexed attributes and location), worklist items, procedure steps | <ul><li>``DICOMMemoryArchiveIndex``</li><li>``DICOMFileArchiveIndex``: one JSON file per document</li></ul> |
| ``DICOMInstanceStore`` | The bytes of composite instances | ``DICOMFileInstanceStore``: Part 10 files in a directory |

A database adapter is a separate package that depends on DcmSwift and
implements ``DICOMArchiveIndex``; an object-storage adapter implements
``DICOMInstanceStore``. Applications choose them, for example an adapter on
the SQLKit database a Vapor application already has.

The `DcmSwiftSQLite` product provides a SQLite adapter on the system SQLite;
only the applications that add it link SQLite. It uses
transactions and a document-version comparison for updates from multiple
connections, indexes top-level UID equality keys and the values of the usual
query keys, and counts the instances, series and modalities of studies and
series in SQL (see Counts below).

`Adapters/DcmSwiftSQLKit` uses the SQLKit database already owned by an
application (PostgreSQL, MySQL, or SQLite). Call its idempotent `migrate()`
once during deployment, before serving archive requests. It stores each
versioned document in one row and indexes exact top-level SOP, Study, and
Series Instance UIDs. Its separate package README describes setup and tests.

```swift
import DcmSwiftSQLKit
import FluentSQL
import SQLKit

guard let database = app.db as? any SQLDatabase else {
    fatalError("The archive requires a SQL database")
}
let index = DICOMSQLKitArchiveIndex(database: database)
try await index.migrate()
let archive = DICOMArchive(index: index, store: DICOMFileInstanceStore(directory: folder))
let worklist = DICOMModalityWorklist(index: index)
let steps = DICOMPerformedProcedureStepService(index: index)
let services = DICOMArchiveServices(archive: archive)
var normalized: [String: DICOMNormalizedService] = [:]
for sopClass in DICOMPerformedProcedureStepService.sopClasses { normalized[sopClass] = steps }
let server = try DICOMServer(
    configuration: configuration, storage: services, query: services, worklist: worklist,
    retrieve: services, storageCommitment: services, normalized: normalized,
    eventLoopGroup: app.eventLoopGroup)
```

### Documents

A ``DICOMArchiveDocument`` holds attributes in the DICOM JSON Model (PS3.18
F), keyed by 8 upper-case hexadecimal digits, with IS and DS values as
strings; service metadata, such as an instance's location; and a version.
An adapter stores them as it likes: a JSON column, extracted columns for the
attributes it indexes, or both.

Each method acts on one document atomically. ``DICOMArchiveIndex/replace(_:in:)``
succeeds only when the stored version is the one read, and stores the next
one; services that change state, such as procedure steps, rely on it so that
several servers can share an index.

The `delete(_:from:)` of ``DICOMArchiveIndex`` taking identifiers removes several documents
together; its default removes them one by one, and a database adapter, such
as the SQLite one, removes them in one transaction. An application that
deletes thousands of instances calls ``DICOMArchive/remove(_:keepingFiles:)``.
Likewise, the `save(_:in:)` of ``DICOMArchiveIndex`` taking several documents saves
them together, and the `index(_:)` of ``DICOMArchive`` taking records indexes several in one
call: a server that receives many instances at once commits them together.

The index entry of an instance holds the attributes of the PS3.4 C.6 key
tables, binary numeric ones (Rows, Columns, Bits Allocated) as numbers, as
the DICOM JSON Model writes them, and the `recordVersion` of
``DICOMArchive/recordVersion`` in its metadata. When an archive written by an
earlier version opens, ``DICOMArchive/upgradeIndex()`` reads the instances of
older entries again, once.

### Queries

``DICOMArchiveIndex/documents(in:matching:)`` receives a ``DICOMQuery``: the
conditions of the C-FIND Identifier, on tag paths, already normalized:

| Constraint | Meaning | Index form |
| --- | --- | --- |
| `equals` | One of the values: UID lists, exact values | The stored values |
| `wildcard` | `*` and `?`, case-sensitive | `LIKE` with `%` and `_`, escaped |
| `personName` | Folded pattern, tried on each component group | ``DICOMQueryMatcher/foldedName(_:)`` of each group |
| `number` | DS and IS by value | A numeric column |
| `range` | Dates and times, in microseconds | The lower bound of ``DICOMQuery/normalizedRange(_:vr:)`` |
| `dateTime` | A DA and its TM sibling as one DT | The same, on the concatenated value |

The index returns every document that may match; the services then filter
them with ``DICOMQueryMatcher``. An adapter may therefore translate only the
conditions it indexes and ignore the others: results stay exact. It must
never be stricter than a condition.

### Counts

C-FIND and QIDO-RS answer the optional return keys of PS3.4 C.3.4 (Number of
Study Related Series and Instances, Number of Series Related Instances,
Modalities in Study, SOP Classes in Study) over every instance of a study or
series, not only those that match. ``DICOMArchiveIndex/summaries(in:groupedBy:values:)``
gives them for the entities of a page as ``DICOMArchiveEntitySummary`` values;
the SQLite index counts them in SQL by the index of its UIDs and values, so the
services read only the instances that match. Its default returns nil: the
services then read every instance of the entities found and count them, as an
index in memory does. Patients are always counted from their instances.

### Concurrency and pages

``DICOMArchive`` holds no state of its own: its methods run where their caller
does, and associations and requests are served side by side, bounded by the
index and the store. ``DICOMArchive/store(_:)`` reads the attributes of a
received instance without its Pixel Data (the data set STOW-RS already decoded,
else the elements before Pixel Data, large values left in the file) before
writing it.

The responses of a C-FIND are made as they are sent, 64 entities at a time:
the first Pending response leaves before the counts of the last entity are
read. QIDO-RS asks the service only for the page `offset` and `limit` select,
through `search(_:level:query:range:context:)` of ``DICOMwebSearchService``,
and ``DICOMArchive/find(_:range:)`` makes the responses of that page alone.
When the index lists entities
(``DICOMArchiveIndex/entities(in:identifiedBy:uids:orderedBy:range:)``, as
`DICOMSQLiteArchiveIndex` does from its index of UIDs), a study, series or
instance query whose conditions are UIDs (universal matching, or the UIDs of
the levels above) reads the instances of the entities of its page only.

An application lists a large collection, such as the tasks of a UPS worklist,
a page at a time with ``DICOMArchiveIndex/documents(in:matching:after:limit:)``:
the documents ordered by identifier, each page after the last identifier of
the one before, so that documents added or removed meanwhile neither repeat
nor hide the others. Its default reads every document and keeps the page;
`DICOMSQLiteArchiveIndex` reads the page alone by its primary key.

C-MOVE and C-GET send their instances as they are read:
`retrieveItems(_:informationModel:context:)` of ``DICOMRetrieveService``
gives their number, which the Pending responses count down, and a sequence
the archive reads from its store 16 at a time. A service that implements only
`retrieve(_:informationModel:context:)` has its array sent the same way.

### Conformance

The `DcmSwiftArchiveConformance` library checks an index without any test
framework: documents, versions and conflicts, collections, queries whose
results must equal the matcher's, pages of documents, and the counts of
``DICOMArchiveIndex/summaries(in:groupedBy:values:)`` when the index gives them.

```swift
import DcmSwiftArchiveConformance

func testConformance() async throws {
    try await DICOMArchiveConformance.check { try await makeEmptyIndex() }
}
```
