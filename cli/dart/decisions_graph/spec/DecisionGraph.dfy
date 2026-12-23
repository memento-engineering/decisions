/**
 * The citation graph of one decision register.
 *
 * Entries cite each other by slug or by legacy id. This module resolves the citations, derives
 * which entries are still in force, and finds the entries that obsolete themselves through a
 * cycle.
 *
 * Reading files and parsing text happen outside: a status and every reference arrive here already
 * classified. Failures are values ([Result]), never exceptions.
 */
module DecisionGraph {

  // This file has two parts. Everything before "Specification" is compiled. Everything after it is
  // ghost: definitions and theorems that the verifier checks and the compiler erases.

  // The public API of the generated Dart. Every other declaration is private there.
  export
    reveals Option, Result, GraphError
    reveals Status, Reference, Entry
    reveals EdgeKind, Edge, PendingReason, PendingEdge
    reveals UnresolvedMode, Graph, Force, ObsoletesCycle
    provides BuildGraph
    provides FindEntry, EntryOf, OutgoingFrom, IncomingTo, PendingFrom, ObsoletedBy, UpdatedBy
    provides ForceOf, IsBinding
    provides ObsoletesCycles
    provides MessageOf

  // ---------------------------------------------------------------------------------------------
  // Data
  // ---------------------------------------------------------------------------------------------

  /** A value that may be absent. */
  datatype Option<T> =
    | /** No value. */ None
    | /** The value [value]. */ Some(value: T)

  /** The outcome of an operation that can fail. */
  datatype Result<T> =
    | /** The operation succeeded with [value]. */ Ok(value: T)
    | /** The operation failed because of [error]. */ Err(error: GraphError)

  /** Why a graph could not be built, or why a query has no answer. */
  datatype GraphError =
    | /** The entries [first] and [second] both have the slug [slug]. */
      DuplicateSlug(slug: string, first: Entry, second: Entry)
    | /**
       * The legacy id [reference] of [second] already names [first]. The two are the same entry
       * when an entry's legacy id repeats its own slug.
       */
      DuplicateReference(reference: string, first: Entry, second: Entry)
    | /** The entry [source] cites [reference], which names no entry of the register. */
      UnresolvedReference(source: string, reference: string)
    | /** A query asked for [reference], which names no entry of the register. */
      UnknownReference(reference: string)
    | /** The status text [status] says nothing about force. */
      UnsupportedStatus(status: string)

  /** The status an entry declares, already parsed. */
  datatype Status =
    | /** Declared as `accepted`. */ StatusAccepted
    | /** Declared as `deprecated`. */ StatusDeprecated
    | /** Declared as `rejected`. */ StatusRejected
    | /** Declared as `superseded by ...`: a cached value that does not remove force by itself. */
      StatusSuperseded
    | /** Any other text, kept as written in [text]. */
      StatusUnsupported(text: string)

  /** A citation as written in an entry. */
  datatype Reference =
    | /** A slug or legacy id of this register. */
      LocalReference(text: string)
    | /** An entry of another register: the text contains `#`. */
      CrossRegisterReference(text: string)

  /** One entry of the register: the part of it that the graph reads. */
  datatype Entry = Entry(
    /** The entry's identity, unique within its register. */
    nameonly slug: string,
    /**
     * The file the entry came from. It identifies the entry in error messages, and no query reads
     * it.
     */
    nameonly file: string,
    /** An identifier kept from an older register, which also names the entry. Most entries have none. */
    nameonly legacyId: Option<string> := None,
    /** The declared status. */
    nameonly status: Status,
    /** The entries this one replaces entirely. */
    nameonly obsoletes: seq<Reference>,
    /** The entries this one amends, which remain in force. */
    nameonly updates: seq<Reference>
  )

  /** The two authored relations between entries. */
  datatype EdgeKind =
    | /** The source entirely replaces the target. */ Obsoletes
    | /** The source amends a target that remains in force. */ Updates

  /** An authored citation whose target is an entry of this register. */
  datatype Edge = Edge(
    /** The slug of the entry that authored the edge. */
    source: string,
    /** The slug of the entry the edge resolves to. */
    target: string,
    /** The target as the source wrote it: a slug or a legacy id. */
    reference: string,
    /** Whether the source obsoletes or updates the target. */
    kind: EdgeKind
  )

  /** Why an authored citation is pending. */
  datatype PendingReason =
    | /** It cites another register. */ CrossRegister
    | /** It is local, and no entry has that slug or legacy id. */ Unresolved

  /** An authored citation without a target in this register. */
  datatype PendingEdge = PendingEdge(
    /** The slug of the entry that authored the edge. */
    source: string,
    /** The target as the source wrote it. */
    reference: string,
    /** Whether the source obsoletes or updates the target. */
    kind: EdgeKind,
    /** Why the edge is pending. */
    reason: PendingReason
  )

  /** What [BuildGraph] does with a local reference that names no entry. */
  datatype UnresolvedMode =
    | /** Fail on the first one. */ FailOnUnresolved
    | /** Keep each one as a pending edge with the reason [Unresolved]. */ KeepUnresolved

  /** The force of an entry, derived from the graph. */
  datatype Force =
    | /** The entry remains in force. */ Binding
    | /** A resolved obsoletes edge replaces the entry. */ Superseded
    | /** The entry is deprecated. */ Vacated
    | /** The entry is rejected. */ Rejected

  /** A register with its citations resolved. Build one with [BuildGraph]. */
  datatype Graph = Graph(
    /** The entries, in register order. */
    entries: seq<Entry>,
    /** The entry that each slug and each legacy id names. */
    references: map<string, Entry>,
    /** The resolved edges, in authored order. */
    edges: seq<Edge>,
    /** The pending edges, in authored order. */
    pendingEdges: seq<PendingEdge>
  )

  /** Entries that obsolete each other, or one entry that obsoletes itself. */
  datatype ObsoletesCycle = ObsoletesCycle(
    /** The slugs of all entries of the cycle, in register order. */
    members: seq<string>
  )

  /** One citation before resolution. */
  datatype AuthoredEdge = AuthoredEdge(
    /** The slug of the entry that authored the edge. */
    source: string,
    /** The target as parsed. */
    reference: Reference,
    /** Whether the source obsoletes or updates the target. */
    kind: EdgeKind
  )

  /** The entries on the way from the entry where a search started to the one it looks at now. */
  datatype Trail =
    | /** The search has not started. */ TrailStart
    | /** One more stop on the trail. */
      TrailStop(
        /** The slugs of the stop: one entry, or several that are known to obsolete each other. */
        members: set<string>,
        /** Whether each of [members] is known to obsolete itself, directly or through others. */
        cyclic: bool,
        /** The slugs that [members] obsolete and the search has not looked at yet. */
        pending: seq<string>,
        /** The stop before this one, which obsoletes a member of this one. */
        before: Trail
      )

  // ---------------------------------------------------------------------------------------------
  // Building
  // ---------------------------------------------------------------------------------------------

  /**
   * Resolves the citations of [entries].
   *
   * Duplicate slugs are checked first, then legacy ids that already name an entry, then unresolved
   * local references, which fail unless [mode] is [KeepUnresolved]. Each check reports
   * the first offence in register order. An entry's obsoletes references come before its updates
   * references.
   */
  function BuildGraph(entries: seq<Entry>, nameonly mode: UnresolvedMode := FailOnUnresolved): Result<Graph> {
    match IndexSlugs(entries, map[])
    case Err(error) => Err(error)
    case Ok(bySlug) =>
      match IndexLegacyIds(entries, bySlug)
      case Err(error) => Err(error)
      case Ok(references) =>
        var authored := AuthoredEdges(entries);
        match FirstUnresolved(authored, references, mode)
        case Some(edge) => Err(UnresolvedReference(edge.source, edge.reference.text))
        case None =>
          Ok(Graph(entries, references, ResolvedEdges(authored, references),
                   PendingEdges(authored, references)))
  }

  /** Adds the slug of each of [entries] to [index], failing on the first slug already there. */
  function {:tailrecursion} IndexSlugs(entries: seq<Entry>, index: map<string,
                                       Entry>): Result<map<string, Entry>> {
    if |entries| == 0 then Ok(index)
    else
      var entry := entries[0];
      if entry.slug in index then Err(DuplicateSlug(entry.slug, index[entry.slug], entry))
      else IndexSlugs(entries[1..], index[entry.slug := entry])
  }

  /** Adds the legacy id of each of [entries] to [index], failing on the first one already there. */
  function {:tailrecursion} IndexLegacyIds(entries: seq<Entry>, index: map<string,
                                           Entry>): Result<map<string, Entry>> {
    if |entries| == 0 then Ok(index)
    else
      var entry := entries[0];
      match entry.legacyId
      case None => IndexLegacyIds(entries[1..], index)
      case Some(id) =>
        if id in index then Err(DuplicateReference(id, index[id], entry))
        else IndexLegacyIds(entries[1..], index[id := entry])
  }

  /** Every citation of [entries], entry by entry, obsoletes before updates. */
  function {:tailrecursion} AuthoredEdges(entries: seq<Entry>): seq<AuthoredEdge> {
    if |entries| == 0 then []
    else
      var entry := entries[0];
      AuthoredFrom(entry.slug, entry.obsoletes, Obsoletes)
      + AuthoredFrom(entry.slug, entry.updates, Updates)
      + AuthoredEdges(entries[1..])
  }

  /** The citations of one entry and one kind, in the order written. */
  function {:tailrecursion} AuthoredFrom(source: string, references: seq<Reference>,
                                         kind: EdgeKind): seq<AuthoredEdge> {
    if |references| == 0 then []
    else [AuthoredEdge(source, references[0], kind)] + AuthoredFrom(source, references[1..], kind)
  }

  /** Whether [reference] is local and absent from [index]. */
  predicate IsUnresolved(reference: Reference, index: map<string, Entry>) {
    match reference
    case CrossRegisterReference(_) => false
    case LocalReference(text) => text !in index
  }

  /** The first unresolved citation when [mode] forbids them, and none otherwise. */
  function {:tailrecursion} FirstUnresolved(authored: seq<AuthoredEdge>, index: map<string, Entry>,
                                            mode: UnresolvedMode)
    : Option<AuthoredEdge>
  {
    if mode == KeepUnresolved || |authored| == 0 then None
    else if IsUnresolved(authored[0].reference, index) then Some(authored[0])
    else FirstUnresolved(authored[1..], index, mode)
  }

  /** The citations that resolve through [index], in order. */
  function {:tailrecursion} ResolvedEdges(authored: seq<AuthoredEdge>, index: map<string, Entry>): seq<Edge> {
    if |authored| == 0 then []
    else ResolvedEdge(authored[0], index) + ResolvedEdges(authored[1..], index)
  }

  /** The edge that [authored] resolves to, or nothing. */
  function ResolvedEdge(authored: AuthoredEdge, index: map<string, Entry>): seq<Edge> {
    match authored.reference
    case CrossRegisterReference(_) => []
    case LocalReference(text) =>
      if text in index then [Edge(authored.source, index[text].slug, text, authored.kind)] else []
  }

  /** The citations that do not resolve through [index], in order. */
  function {:tailrecursion} PendingEdges(authored: seq<AuthoredEdge>, index: map<string,
                                         Entry>): seq<PendingEdge> {
    if |authored| == 0 then []
    else PendingFor(authored[0], index) + PendingEdges(authored[1..], index)
  }

  /** The pending edge that [authored] leaves, or nothing. */
  function PendingFor(authored: AuthoredEdge, index: map<string, Entry>): seq<PendingEdge> {
    match authored.reference
    case CrossRegisterReference(text) =>
      [PendingEdge(authored.source, text, authored.kind, CrossRegister)]
    case LocalReference(text) =>
      if text in index then [] else [PendingEdge(authored.source, text, authored.kind, Unresolved)]
  }

  // ---------------------------------------------------------------------------------------------
  // Queries
  // ---------------------------------------------------------------------------------------------

  /** The entry that the slug or legacy id [reference] names, if there is one. */
  function FindEntry(graph: Graph, reference: string): Option<Entry> {
    if reference in graph.references then Some(graph.references[reference]) else None
  }

  /** The entry that [reference] names, or [UnknownReference]. */
  function EntryOf(graph: Graph, reference: string): Result<Entry> {
    match FindEntry(graph, reference)
    case Some(entry) => Ok(entry)
    case None => Err(UnknownReference(reference))
  }

  /** The resolved edges that [reference] authored: those of [kind], or all of them without one. */
  function OutgoingFrom(graph: Graph, reference: string, nameonly kind: Option<EdgeKind> := None)
    : Result<seq<Edge>>
  {
    match EntryOf(graph, reference)
    case Err(error) => Err(error)
    case Ok(entry) => Ok(EdgesFrom(graph.edges, entry.slug, kind))
  }

  /** The resolved edges that target [reference]: those of [kind], or all of them without one. */
  function IncomingTo(graph: Graph, reference: string, nameonly kind: Option<EdgeKind> := None)
    : Result<seq<Edge>>
  {
    match EntryOf(graph, reference)
    case Err(error) => Err(error)
    case Ok(entry) => Ok(EdgesTo(graph.edges, entry.slug, kind))
  }

  /** The pending edges that [reference] authored: those of [kind], or all of them without one. */
  function PendingFrom(graph: Graph, reference: string, nameonly kind: Option<EdgeKind> := None)
    : Result<seq<PendingEdge>>
  {
    match EntryOf(graph, reference)
    case Err(error) => Err(error)
    case Ok(entry) => Ok(PendingEdgesFrom(graph.pendingEdges, entry.slug, kind))
  }

  /** The slugs of the entries that entirely replace [reference], one for each edge. */
  function ObsoletedBy(graph: Graph, reference: string): Result<seq<string>> {
    match IncomingTo(graph, reference, kind := Some(Obsoletes))
    case Err(error) => Err(error)
    case Ok(edges) => Ok(Sources(edges))
  }

  /** The slugs of the entries that amend [reference], one for each edge. */
  function UpdatedBy(graph: Graph, reference: string): Result<seq<string>> {
    match IncomingTo(graph, reference, kind := Some(Updates))
    case Err(error) => Err(error)
    case Ok(edges) => Ok(Sources(edges))
  }

  /**
   * The force of [reference].
   *
   * A resolved obsoletes edge wins over the declared status. A `superseded by ...` status without
   * such an edge is stale, so the entry still binds.
   */
  function ForceOf(graph: Graph, reference: string): Result<Force> {
    match EntryOf(graph, reference)
    case Err(error) => Err(error)
    case Ok(entry) =>
      if IsObsoleted(graph.edges, entry.slug) then Ok(Superseded)
      else
        match entry.status
        case StatusAccepted | StatusSuperseded => Ok(Binding)
        case StatusDeprecated => Ok(Vacated)
        case StatusRejected => Ok(Rejected)
        case StatusUnsupported(text) => Err(UnsupportedStatus(text))
  }

  /** Whether [reference] remains in force. It fails when [ForceOf] fails. */
  function IsBinding(graph: Graph, reference: string): Result<bool> {
    match ForceOf(graph, reference)
    case Err(error) => Err(error)
    case Ok(force) => Ok(force == Binding)
  }

  /** What went wrong, in words for a person: it names the files or the reference at fault. */
  function MessageOf(error: GraphError): string {
    match error
    case DuplicateSlug(slug, first, second) =>
      "duplicate slug \"" + slug + "\" in \"" + first.file + "\" and \"" + second.file + "\""
    case DuplicateReference(reference, first, second) =>
      "duplicate reference \"" + reference + "\" in \"" + first.file + "\" and \"" + second.file + "\""
    case UnresolvedReference(source, reference) =>
      "\"" + source + "\" points at unknown local entry \"" + reference + "\""
    case UnknownReference(reference) => "unknown entry reference \"" + reference + "\""
    case UnsupportedStatus(status) => "unsupported status \"" + status + "\""
  }

  /** Whether one of [edges] obsoletes the entry [slug]. */
  predicate IsObsoleted(edges: seq<Edge>, slug: string) {
    exists edge <- edges :: edge.kind == Obsoletes && edge.target == slug
  }

  /** Whether the filter [wanted] admits [kind]. No filter admits both kinds. */
  predicate Admits(wanted: Option<EdgeKind>, kind: EdgeKind) {
    match wanted
    case None => true
    case Some(only) => only == kind
  }

  /** The [edges] with the source [slug] that [kind] admits, in order. */
  function {:tailrecursion} EdgesFrom(edges: seq<Edge>, slug: string, kind: Option<EdgeKind>): seq<Edge> {
    if |edges| == 0 then []
    else if edges[0].source == slug && Admits(kind, edges[0].kind)
    then [edges[0]] + EdgesFrom(edges[1..], slug, kind)
    else EdgesFrom(edges[1..], slug, kind)
  }

  /** The [edges] with the target [slug] that [kind] admits, in order. */
  function {:tailrecursion} EdgesTo(edges: seq<Edge>, slug: string, kind: Option<EdgeKind>): seq<Edge> {
    if |edges| == 0 then []
    else if edges[0].target == slug && Admits(kind, edges[0].kind)
    then [edges[0]] + EdgesTo(edges[1..], slug, kind)
    else EdgesTo(edges[1..], slug, kind)
  }

  /** The pending [edges] with the source [slug] that [kind] admits, in order. */
  function {:tailrecursion} PendingEdgesFrom(edges: seq<PendingEdge>, slug: string,
                                             kind: Option<EdgeKind>): seq<PendingEdge> {
    if |edges| == 0 then []
    else if edges[0].source == slug && Admits(kind, edges[0].kind)
    then [edges[0]] + PendingEdgesFrom(edges[1..], slug, kind)
    else PendingEdgesFrom(edges[1..], slug, kind)
  }

  /** The source of each of [edges], in order. */
  function {:tailrecursion} Sources(edges: seq<Edge>): seq<string> {
    if |edges| == 0 then [] else [edges[0].source] + Sources(edges[1..])
  }

  // ---------------------------------------------------------------------------------------------
  // Cycles
  // ---------------------------------------------------------------------------------------------

  /**
   * The cycles of resolved obsoletes edges, in the register order of their first members.
   *
   * Entries belong to one cycle when each leads to the other by following obsoletes edges, so two
   * rings that share an entry are one cycle, and no entry is in two. An entry that is superseded by
   * a member of a cycle, but does not lie on one, is not listed. Updates edges and pending edges
   * never form a cycle.
   */
  function ObsoletesCycles(graph: Graph): seq<ObsoletesCycle> {
    CyclesInOrder(graph.entries, CyclesFrom(graph.edges, graph.entries, TrailStart, {}, []), {})
  }

  /**
   * [found] and the cycles that a depth-first search still finds.
   *
   * The search follows obsoletes edges from each of [starts]. When it comes back to a stop of
   * [trail], everything from that stop on is one cycle and becomes one stop. When the last stop has
   * nothing pending, it can grow no more, and its members are [done].
   */
  function {:tailrecursion} CyclesFrom(edges: seq<Edge>, starts: seq<Entry>, trail: Trail, done: set<string>,
                                       found: seq<set<string>>): seq<set<string>>
    decreases Unvisited(edges, starts, trail, done), PendingCount(trail), |starts| + Length(trail)
  {
    match trail
    case TrailStart =>
      if |starts| == 0 then found
      else if starts[0].slug in done then CyclesFrom(edges, starts[1..], TrailStart, done, found)
      else CyclesFrom(edges, starts[1..], StopAt(edges, starts[0].slug, TrailStart), done, found)
    case TrailStop(members, cyclic, pending, before) =>
      if |pending| == 0 then
        CyclesFrom(edges, starts, before, done + members, if cyclic then found + [members] else found)
      else
        var rest := TrailStop(members, cyclic, pending[1..], before);
        if pending[0] in done then CyclesFrom(edges, starts, rest, done, found)
        else if IsOnTrail(rest, pending[0]) then CyclesFrom(edges, starts, ClosedAt(rest, pending[0]), done, found)
        else CyclesFrom(edges, starts, StopAt(edges, pending[0], rest), done, found)
  }

  /** The trail [before] with one more stop, the entry [slug]. */
  function StopAt(edges: seq<Edge>, slug: string, before: Trail): Trail
    ensures OnTrail(StopAt(edges, slug, before)) == {slug} + OnTrail(before)
    ensures Pending(StopAt(edges, slug, before)) <= Ends(ObsoletesSteps(edges)) + Pending(before)
  {
    TrailStop({slug}, false, ObsoletedFrom(edges, slug), before)
  }

  /** The slugs that the entry [slug] obsoletes, in the order of [edges]. */
  function {:tailrecursion} ObsoletedFrom(edges: seq<Edge>, slug: string): seq<string>
    ensures forall target :: target in ObsoletedFrom(edges, slug) <==> (slug, target) in ObsoletesSteps(edges)
  {
    if |edges| == 0 then []
    else if edges[0].kind == Obsoletes && edges[0].source == slug
    then [edges[0].target] + ObsoletedFrom(edges[1..], slug)
    else ObsoletedFrom(edges[1..], slug)
  }

  /** Whether [slug] is a member of one of the stops of [trail]. */
  predicate {:tailrecursion} IsOnTrail(trail: Trail, slug: string)
    ensures IsOnTrail(trail, slug) <==> slug in OnTrail(trail)
  {
    match trail
    case TrailStart => false
    case TrailStop(members, _, _, before) => if slug in members then true else IsOnTrail(before, slug)
  }

  /** [trail] with every stop from the one that has [slug] on joined into one cycle. */
  function {:tailrecursion} ClosedAt(trail: Trail, slug: string): Trail
    requires IsOnTrail(trail, slug)
    decreases Length(trail)
    ensures OnTrail(ClosedAt(trail, slug)) == OnTrail(trail)
    ensures Pending(ClosedAt(trail, slug)) == Pending(trail)
    ensures PendingCount(ClosedAt(trail, slug)) == PendingCount(trail)
  {
    match trail
    case TrailStart => TrailStart
    case TrailStop(members, _, pending, before) =>
      if slug in members then TrailStop(members, true, pending, before)
      else ClosedAt(Joined(members, pending, before), slug)
  }

  /** The trail [before] with [members] and [pending] added to its last stop. */
  function Joined(members: set<string>, pending: seq<string>, before: Trail): Trail
    ensures Length(Joined(members, pending, before)) == Length(before)
    ensures before.TrailStop? ==>
              var joined := Joined(members, pending, before);
              && OnTrail(joined) == members + OnTrail(before)
              && Pending(joined) == (set slug <- pending) + Pending(before)
              && PendingCount(joined) == |pending| + PendingCount(before)
  {
    match before
    case TrailStart => TrailStart
    case TrailStop(others, cyclic, more, start) => TrailStop(others + members, cyclic, pending + more, start)
  }

  /**
   * The cycles among [cycles] that have one of [entries] and none of [reported], each with its
   * members in the order of [entries].
   */
  function {:tailrecursion} CyclesInOrder(entries: seq<Entry>, cycles: seq<set<string>>,
                                          reported: set<string>): seq<ObsoletesCycle>
  {
    if |entries| == 0 then []
    else if entries[0].slug in reported then CyclesInOrder(entries[1..], cycles, reported)
    else
      match CycleWith(cycles, entries[0].slug)
      case None => CyclesInOrder(entries[1..], cycles, reported)
      case Some(cycle) =>
        [ObsoletesCycle(SlugsIn(entries, cycle))] + CyclesInOrder(entries[1..], cycles, reported + cycle)
  }

  /** The first of [cycles] that has the member [slug], if there is one. */
  function {:tailrecursion} CycleWith(cycles: seq<set<string>>, slug: string): Option<set<string>> {
    if |cycles| == 0 then None
    else if slug in cycles[0] then Some(cycles[0])
    else CycleWith(cycles[1..], slug)
  }

  /** The slugs of those [entries] whose slug is in [slugs], in register order. */
  function {:tailrecursion} SlugsIn(entries: seq<Entry>, slugs: set<string>): seq<string> {
    if |entries| == 0 then []
    else if entries[0].slug in slugs then [entries[0].slug] + SlugsIn(entries[1..], slugs)
    else SlugsIn(entries[1..], slugs)
  }

  // =============================================================================================
  // Specification (ghost from here on)
  // =============================================================================================

  // A step is a pair of slugs: where it starts and where it ends.

  /** The steps from each obsoleting entry to the entry it obsoletes. */
  ghost function ObsoletesSteps(edges: seq<Edge>): set<(string, string)> {
    set edge <- edges | edge.kind == Obsoletes :: (edge.source, edge.target)
  }

  /** The steps from each obsoleted entry to the entry that obsoletes it. */
  ghost function ObsoletedBySteps(edges: seq<Edge>): set<(string, string)> {
    set edge <- edges | edge.kind == Obsoletes :: (edge.target, edge.source)
  }

  /** Every slug that some step ends at. */
  ghost function Ends(steps: set<(string, string)>): set<string> {
    set step <- steps :: step.1
  }

  // --- Why the search for cycles ends ----------------------------------------------------------

  /** The members of all stops of [trail]. */
  ghost function OnTrail(trail: Trail): set<string> {
    match trail
    case TrailStart => {}
    case TrailStop(members, _, _, before) => members + OnTrail(before)
  }

  /** The pending slugs of all stops of [trail]. */
  ghost function Pending(trail: Trail): set<string> {
    match trail
    case TrailStart => {}
    case TrailStop(_, _, pending, before) => (set slug <- pending) + Pending(before)
  }

  ghost function PendingCount(trail: Trail): nat {
    match trail
    case TrailStart => 0
    case TrailStop(_, _, pending, before) => |pending| + PendingCount(before)
  }

  ghost function Length(trail: Trail): nat {
    match trail
    case TrailStart => 0
    case TrailStop(_, _, _, before) => 1 + Length(before)
  }

  /** The slugs that the search can still add to the trail. */
  ghost function Unvisited(edges: seq<Edge>, starts: seq<Entry>, trail: Trail,
                           done: set<string>): set<string> {
    Ends(ObsoletesSteps(edges)) + (set entry <- starts :: entry.slug) + Pending(trail) - done - OnTrail(trail)
  }

  // --- What makes a register well formed -------------------------------------------------------

  /** Whether [entry] answers to [reference]. */
  ghost predicate NamedBy(entry: Entry, reference: string) {
    entry.slug == reference || entry.legacyId == Some(reference)
  }

  ghost predicate DistinctSlugs(entries: seq<Entry>) {
    forall i, j | 0 <= i < j < |entries| :: entries[i].slug != entries[j].slug
  }

  /** The legacy id of entry [j], if any, is no entry's slug and no earlier entry's legacy id. */
  ghost predicate FreshLegacyId(entries: seq<Entry>, j: nat)
    requires j < |entries|
  {
    entries[j].legacyId.Some? ==>
      && (forall i | 0 <= i < |entries| :: entries[i].slug != entries[j].legacyId.value)
      && (forall i | 0 <= i < j :: entries[i].legacyId != entries[j].legacyId)
  }

  ghost predicate FreshLegacyIds(entries: seq<Entry>, n: nat)
    requires n <= |entries|
  {
    forall j: nat | j < n :: FreshLegacyId(entries, j)
  }

  /** No two entries, and no entry twice, answer to one reference. */
  ghost predicate WellNamed(entries: seq<Entry>) {
    DistinctSlugs(entries) && FreshLegacyIds(entries, |entries|)
  }

  ghost function ReferencesOf(entry: Entry, kind: EdgeKind): seq<Reference> {
    if kind == Obsoletes then entry.obsoletes else entry.updates
  }

  /** [references] maps exactly the slugs and legacy ids of [entries], each to its entry. */
  ghost predicate IsIndex(entries: seq<Entry>, references: map<string, Entry>) {
    && (forall r | r in references :: references[r] in entries && NamedBy(references[r], r))
    && (forall e, r | e in entries && NamedBy(e, r) :: r in references && references[r] == e)
  }

  /** [edge] resolves a citation that one of [entries] wrote. */
  ghost predicate IsAuthoredEdge(entries: seq<Entry>, edge: Edge) {
    exists source, target ::
      && source in entries && target in entries
      && edge.source == source.slug && edge.target == target.slug
      && NamedBy(target, edge.reference)
      && LocalReference(edge.reference) in ReferencesOf(source, edge.kind)
  }

  /** [edge] is a citation that one of [entries] wrote and that names none of them. */
  ghost predicate IsAuthoredPending(entries: seq<Entry>, edge: PendingEdge) {
    exists source ::
      && source in entries && edge.source == source.slug
      && match edge.reason
         case CrossRegister => CrossRegisterReference(edge.reference) in ReferencesOf(source, edge.kind)
         case Unresolved =>
           && LocalReference(edge.reference) in ReferencesOf(source, edge.kind)
           && forall e | e in entries :: !NamedBy(e, edge.reference)
  }

  /** What [BuildGraph] guarantees about a graph it returns. */
  ghost predicate Valid(graph: Graph) {
    && WellNamed(graph.entries)
    && IsIndex(graph.entries, graph.references)
    && (forall edge | edge in graph.edges :: IsAuthoredEdge(graph.entries, edge))
    && (forall edge | edge in graph.pendingEdges :: IsAuthoredPending(graph.entries, edge))
  }

  // --- Resolution ------------------------------------------------------------------------------

  ghost predicate IsSlugIndex(entries: seq<Entry>, index: map<string, Entry>) {
    && (forall e | e in entries :: e.slug in index && index[e.slug] == e)
    && (forall k | k in index :: index[k] in entries && index[k].slug == k)
  }

  /** [second] is the first entry to repeat a slug, and [first] is the earlier entry that has it. */
  ghost predicate FirstDuplicateSlug(entries: seq<Entry>, slug: string, first: Entry, second: Entry) {
    exists i: nat, j: nat ::
      && i < j < |entries| && entries[i] == first && entries[j] == second
      && first.slug == slug && second.slug == slug && DistinctSlugs(entries[..j])
  }

  /** The state of the legacy id index after the first [n] entries. */
  ghost predicate IsPartialIndex(entries: seq<Entry>, n: nat, index: map<string, Entry>)
    requires n <= |entries|
  {
    && (forall e | e in entries :: e.slug in index && index[e.slug] == e)
    && (forall i: nat | i < n && entries[i].legacyId.Some? ::
          entries[i].legacyId.value in index && index[entries[i].legacyId.value] == entries[i])
    && (forall k | k in index ::
          || (index[k] in entries && index[k].slug == k)
          || (exists i: nat :: i < n && entries[i] == index[k] && entries[i].legacyId == Some(k)))
  }

  /**
   * [second] is the first entry whose legacy id was taken, and [first] is the entry that has it:
   * any entry with that slug, or else an earlier entry with that legacy id.
   */
  ghost predicate FirstDuplicateReference(entries: seq<Entry>, reference: string, first: Entry,
                                          second: Entry) {
    exists j: nat ::
      && j < |entries| && entries[j] == second && second.legacyId == Some(reference)
      && FreshLegacyIds(entries, j)
      && ((first in entries && first.slug == reference)
          || exists i: nat :: i < j && entries[i] == first && first.legacyId == Some(reference))
  }

  /** [error] is the first duplicate slug of [entries]. */
  ghost predicate IsSlugError(entries: seq<Entry>, error: GraphError) {
    error.DuplicateSlug? && FirstDuplicateSlug(entries, error.slug, error.first, error.second)
  }

  /** [error] is the first duplicate reference of [entries]. */
  ghost predicate IsReferenceError(entries: seq<Entry>, error: GraphError) {
    error.DuplicateReference? && FirstDuplicateReference(entries, error.reference, error.first, error.second)
  }

  lemma IndexSlugsSpec(done: seq<Entry>, rest: seq<Entry>, index: map<string, Entry>)
    requires DistinctSlugs(done) && IsSlugIndex(done, index)
    ensures match IndexSlugs(rest, index)
            case Ok(m) => DistinctSlugs(done + rest) && IsSlugIndex(done + rest, m)
            case Err(error) => IsSlugError(done + rest, error)
    decreases rest
  {
    if |rest| == 0 {
      assert done + rest == done;
    } else {
      var entry := rest[0];
      var all := done + rest;
      if entry.slug in index {
        var i :| 0 <= i < |done| && done[i] == index[entry.slug];
        assert all[..|done|] == done;
        assert all[i] == index[entry.slug] && all[|done|] == entry;
      } else {
        assert done + [entry] + rest[1..] == all;
        IndexSlugsSpec(done + [entry], rest[1..], index[entry.slug := entry]);
      }
    }
  }

  lemma IndexLegacyIdsSpec(entries: seq<Entry>, n: nat, index: map<string, Entry>)
    requires n <= |entries| && FreshLegacyIds(entries, n) && IsPartialIndex(entries, n, index)
    ensures match IndexLegacyIds(entries[n..], index)
            case Ok(m) => FreshLegacyIds(entries, |entries|) && IsPartialIndex(entries, |entries|, m)
            case Err(error) => IsReferenceError(entries, error)
    decreases |entries| - n
  {
    if n < |entries| {
      var entry := entries[n];
      assert entries[n..][0] == entry && entries[n..][1..] == entries[n + 1..];
      match entry.legacyId
      case None =>
        IndexLegacyIdsSpec(entries, n + 1, index);
      case Some(id) =>
        if id !in index {
          assert FreshLegacyId(entries, n);
          var index' := index[id := entry];
          forall k | k in index'
            ensures || (index'[k] in entries && index'[k].slug == k)
                    || (exists i: nat :: i < n + 1 && entries[i] == index'[k] && entries[i].legacyId == Some(k))
          {
            if k == id { assert entries[n] == index'[k]; }
          }
          IndexLegacyIdsSpec(entries, n + 1, index');
        }
    }
  }

  lemma PartialIndexIsIndex(entries: seq<Entry>, references: map<string, Entry>)
    requires IsPartialIndex(entries, |entries|, references)
    ensures IsIndex(entries, references)
  {
    forall e, r | e in entries && NamedBy(e, r)
      ensures r in references && references[r] == e
    {
      var i: nat :| i < |entries| && entries[i] == e;
    }
  }

  // --- Edges -----------------------------------------------------------------------------------

  ghost predicate IsAuthored(entries: seq<Entry>, authored: AuthoredEdge) {
    exists source ::
      source in entries && authored.source == source.slug
      && authored.reference in ReferencesOf(source, authored.kind)
  }

  lemma AuthoredFromSpec(source: string, references: seq<Reference>, kind: EdgeKind)
    ensures forall a :: a in AuthoredFrom(source, references, kind)
                        <==> a.source == source && a.kind == kind && a.reference in references
  {
    if |references| > 0 {
      AuthoredFromSpec(source, references[1..], kind);
      assert references == [references[0]] + references[1..];
    }
  }

  lemma AuthoredEdgesSpec(entries: seq<Entry>)
    ensures forall a :: a in AuthoredEdges(entries) <==> IsAuthored(entries, a)
  {
    if |entries| > 0 {
      var entry := entries[0];
      AuthoredFromSpec(entry.slug, entry.obsoletes, Obsoletes);
      AuthoredFromSpec(entry.slug, entry.updates, Updates);
      AuthoredEdgesSpec(entries[1..]);
      assert entries == [entry] + entries[1..];
      forall a ensures a in AuthoredEdges(entries) <==> IsAuthored(entries, a) {
        if a in AuthoredEdges(entries[1..]) {
          var source :| source in entries[1..] && a.source == source.slug
                        && a.reference in ReferencesOf(source, a.kind);
          assert source in entries;
        }
        if IsAuthored(entries, a) {
          var source :| source in entries && a.source == source.slug
                        && a.reference in ReferencesOf(source, a.kind);
          if source != entry {
            assert source in entries[1..];
            assert IsAuthored(entries[1..], a);
          }
        }
        if a in AuthoredFrom(entry.slug, entry.obsoletes, Obsoletes)
           || a in AuthoredFrom(entry.slug, entry.updates, Updates) {
          assert entry in entries && a.reference in ReferencesOf(entry, a.kind);
        }
      }
    }
  }

  lemma ResolvedEdgesSpec(authored: seq<AuthoredEdge>, index: map<string, Entry>)
    ensures forall edge :: edge in ResolvedEdges(authored, index)
              <==> exists a :: a in authored && edge in ResolvedEdge(a, index)
  {
    if |authored| > 0 {
      ResolvedEdgesSpec(authored[1..], index);
      assert authored == [authored[0]] + authored[1..];
    }
  }

  lemma PendingEdgesSpec(authored: seq<AuthoredEdge>, index: map<string, Entry>)
    ensures forall edge :: edge in PendingEdges(authored, index)
              <==> exists a :: a in authored && edge in PendingFor(a, index)
  {
    if |authored| > 0 {
      PendingEdgesSpec(authored[1..], index);
      assert authored == [authored[0]] + authored[1..];
    }
  }

  /** [edge] is the first of [authored] that is local and names no entry. */
  ghost predicate IsFirstUnresolved(entries: seq<Entry>, authored: seq<AuthoredEdge>, edge: AuthoredEdge) {
    exists k: nat ::
      && k < |authored| && authored[k] == edge && NamesNothing(entries, edge.reference)
      && forall i: nat | i < k :: !NamesNothing(entries, authored[i].reference)
  }

  ghost predicate NamesNothing(entries: seq<Entry>, reference: Reference) {
    reference.LocalReference? && forall e | e in entries :: !NamedBy(e, reference.text)
  }

  lemma FirstUnresolvedSpec(entries: seq<Entry>, authored: seq<AuthoredEdge>, index: map<string,
                            Entry>, mode: UnresolvedMode)
    requires IsIndex(entries, index)
    ensures match FirstUnresolved(authored, index, mode)
            case Some(edge) => mode == FailOnUnresolved && IsFirstUnresolved(entries, authored, edge)
            case None => mode == KeepUnresolved || forall a | a in authored :: !NamesNothing(entries, a.reference)
  {
    if mode == FailOnUnresolved && |authored| > 0 {
      var head := authored[0];
      assert IsUnresolved(head.reference, index) <==> NamesNothing(entries, head.reference) by {
        if head.reference.LocalReference? && head.reference.text in index {
          assert NamedBy(index[head.reference.text], head.reference.text);
        }
      }
      if IsUnresolved(head.reference, index) {
        assert authored[0] == head;
      } else {
        var rest := authored[1..];
        FirstUnresolvedSpec(entries, rest, index, mode);
        match FirstUnresolved(rest, index, mode)
        case Some(edge) =>
          var k: nat :| k < |rest| && rest[k] == edge && NamesNothing(entries, edge.reference)
                        && forall i: nat | i < k :: !NamesNothing(entries, rest[i].reference);
          assert authored[k + 1] == edge;
          forall i: nat | i < k + 1 ensures !NamesNothing(entries, authored[i].reference) {
            if i > 0 { assert authored[i] == rest[i - 1]; }
          }
        case None =>
          assert authored == [head] + rest;
      }
    }
  }

  // --- Order -----------------------------------------------------------------------------------

  /**
   * [result] shows exactly those elements of [source] that [keep] admits, in the order of [source]
   * and each as often as it stands there: [at] gives their positions.
   */
  ghost predicate ListsAt<T(!new), R(!new)>(source: seq<T>, keep: T -> bool, shows: (T, R) -> bool,
                                            result: seq<R>, at: seq<int>)
  {
    && |at| == |result|
    && (forall i, j | 0 <= i < j < |at| :: at[i] < at[j])
    && (forall k | 0 <= k < |at| :: 0 <= at[k] < |source| && keep(source[at[k]]) && shows(source[at[k]], result[k]))
    && (forall i | 0 <= i < |source| && keep(source[i]) :: i in at)
  }

  /** [result] shows exactly those elements of [source] that [keep] admits, in the order of [source]. */
  ghost predicate ListsInOrder<T(!new), R(!new)>(source: seq<T>, keep: T -> bool, shows: (T,
                                 R) -> bool, result: seq<R>) {
    exists at :: ListsAt(source, keep, shows, result, at)
  }

  lemma ListsNothing<T(!new), R(!new)>(keep: T -> bool, shows: (T, R) -> bool)
    ensures ListsInOrder([], keep, shows, [])
  {
    assert ListsAt([], keep, shows, [], []);
  }

  /** One more element in front of the source, and in front of the result when [keep] admits it. */
  lemma {:induction false} ListsOneMore<T(!new), R(!new)>(head: T, rest: seq<T>, keep: T -> bool,
                                          shows: (T, R) -> bool, shown: seq<R>, others: seq<R>)
    requires ListsInOrder(rest, keep, shows, others)
    requires if keep(head) then |shown| == 1 && shows(head, shown[0]) else shown == []
    ensures ListsInOrder([head] + rest, keep, shows, shown + others)
  {
    var at :| ListsAt(rest, keep, shows, others, at);
    var first := if keep(head) then [0] else [];
    var all := OneFurther(first, at);
    MovedPositions(head, rest, keep, shows, shown, others, first, at, all);
    MovedAreAll(head, rest, keep, first, at, all);
    assert ListsAt([head] + rest, keep, shows, shown + others, all);
  }

  /** The positions [first], then each of [at] moved by one. */
  lemma {:induction false} OneFurther(first: seq<int>, at: seq<int>) returns (all: seq<int>)
    ensures |all| == |first| + |at|
    ensures forall k | 0 <= k < |first| :: all[k] == first[k]
    ensures forall k | |first| <= k < |all| :: all[k] == at[k - |first|] + 1
  {
    all := first + seq(|at|, k requires 0 <= k < |at| => at[k] + 1);
  }

  lemma {:induction false} MovedAreAll<T(!new)>(head: T, rest: seq<T>, keep: T -> bool,
                                         first: seq<int>, at: seq<int>, all: seq<int>)
    requires |all| == |first| + |at|
    requires keep(head) ==> |first| == 1 && all[0] == 0
    requires forall k | |first| <= k < |all| :: all[k] == at[k - |first|] + 1
    requires forall i | 0 <= i < |rest| && keep(rest[i]) :: i in at
    ensures var source := [head] + rest;
            forall i | 0 <= i < |source| && keep(source[i]) :: i in all
  {
    var source := [head] + rest;
    forall i | 0 <= i < |source| && keep(source[i]) ensures i in all {
      if i > 0 {
        assert source[i] == rest[i - 1];
        var k :| 0 <= k < |at| && at[k] == i - 1;
        assert all[|first| + k] == i;
      }
    }
  }

  /** The part of [ListsOneMore] about the positions one by one. */
  lemma {:induction false} MovedPositions<T(!new), R(!new)>(head: T, rest: seq<T>, keep: T -> bool,
                                            shows: (T, R) -> bool, shown: seq<R>,
                                         others: seq<R>, first: seq<int>, at: seq<int>, all: seq<int>)
    requires |at| == |others| && |all| == |first| + |at| && |shown| == |first|
    requires forall i, j | 0 <= i < j < |at| :: at[i] < at[j]
    requires forall k | 0 <= k < |at| :: 0 <= at[k] < |rest| && keep(rest[at[k]]) && shows(rest[at[k]], others[k])
    requires if keep(head) then |shown| == 1 && shows(head, shown[0]) && first == [0] else shown == []
    requires forall k | 0 <= k < |first| :: all[k] == first[k]
    requires forall k | |first| <= k < |all| :: all[k] == at[k - |first|] + 1
    ensures forall i, j | 0 <= i < j < |all| :: all[i] < all[j]
    ensures var source := [head] + rest;
            forall k | 0 <= k < |all| ::
              0 <= all[k] < |source| && keep(source[all[k]]) && shows(source[all[k]], (shown + others)[k])
  {
  }

  // A place in a register is an entry's position, a kind, and a position in its references of that
  // kind.

  ghost predicate IsPlace(entries: seq<Entry>, place: (nat, EdgeKind, nat)) {
    place.0 < |entries| && place.2 < |ReferencesOf(entries[place.0], place.1)|
  }

  /** The reference that stands at [place]. */
  ghost function CitedAt(entries: seq<Entry>, place: (nat, EdgeKind, nat)): Reference
    requires IsPlace(entries, place)
  {
    ReferencesOf(entries[place.0], place.1)[place.2]
  }

  /** The authored order: entry by entry, obsoletes before updates, then as written. */
  ghost predicate ComesBefore(a: (nat, EdgeKind, nat), b: (nat, EdgeKind, nat)) {
    if a.0 != b.0 then a.0 < b.0
    else if a.1 != b.1 then a.1 == Obsoletes
    else a.2 < b.2
  }

  /** [places] are exactly the places whose reference [keep] admits, in authored order. */
  ghost predicate ArePlaces(entries: seq<Entry>, keep: Reference -> bool, places: seq<(nat, EdgeKind, nat)>) {
    && (forall i, j | 0 <= i < j < |places| :: ComesBefore(places[i], places[j]))
    && (forall place | place in places :: IsPlace(entries, place) && keep(CitedAt(entries, place)))
    && (forall place | IsPlace(entries, place) && keep(CitedAt(entries, place)) :: place in places)
  }

  lemma AuthoredFromInOrder(source: string, references: seq<Reference>, kind: EdgeKind)
    ensures var authored := AuthoredFrom(source, references, kind);
            && |authored| == |references|
            && forall i | 0 <= i < |authored| :: authored[i] == AuthoredEdge(source, references[i], kind)
  {
    if |references| > 0 {
      AuthoredFromInOrder(source, references[1..], kind);
    }
  }

  /** The place that each of [AuthoredEdges] comes from. */
  lemma AuthoredPlaces(entries: seq<Entry>) returns (at: seq<(nat, EdgeKind, nat)>)
    ensures ArePlaces(entries, _ => true, at)
    ensures |at| == |AuthoredEdges(entries)|
    ensures forall k | 0 <= k < |at| ::
              && IsPlace(entries, at[k])
              && AuthoredEdges(entries)[k] == AuthoredEdge(entries[at[k].0].slug, CitedAt(entries, at[k]), at[k].1)
  {
    if |entries| == 0 {
      at := [];
    } else {
      var entry := entries[0];
      var rest := entries[1..];
      AuthoredFromInOrder(entry.slug, entry.obsoletes, Obsoletes);
      AuthoredFromInOrder(entry.slug, entry.updates, Updates);
      var others := AuthoredPlaces(rest);
      var first: seq<(nat, EdgeKind, nat)> := seq(|entry.obsoletes|, i requires 0 <= i => (0, Obsoletes, i));
      var second: seq<(nat, EdgeKind, nat)> := seq(|entry.updates|, i requires 0 <= i => (0, Updates, i));
      var moved: seq<(nat, EdgeKind, nat)> :=
        seq(|others|, k requires 0 <= k < |others| => (others[k].0 + 1, others[k].1, others[k].2));
      at := first + second + moved;
      forall place: (nat, EdgeKind, nat) | IsPlace(entries, place) ensures place in at {
        if place.0 == 0 {
          if place.1 == Obsoletes {
            assert first[place.2] == place;
          } else {
            assert second[place.2] == place;
          }
        } else {
          var other: (nat, EdgeKind, nat) := (place.0 - 1, place.1, place.2);
          assert IsPlace(rest, other);
          assert other in others;
          var k :| 0 <= k < |others| && others[k] == other;
          assert moved[k] == place;
        }
      }
      forall i, j | 0 <= i < j < |at| ensures ComesBefore(at[i], at[j]) {
        var n := |first + second|;
        if i >= n {
          assert ComesBefore(others[i - n], others[j - n]);
        }
      }
      forall k | 0 <= k < |at|
        ensures IsPlace(entries, at[k])
        ensures AuthoredEdges(entries)[k] == AuthoredEdge(entries[at[k].0].slug, CitedAt(entries, at[k]), at[k].1)
      {
        var n := |first + second|;
        if k >= n {
          assert at[k] == moved[k - n];
          assert IsPlace(rest, others[k - n]);
          assert AuthoredEdges(entries)[k] == AuthoredEdges(rest)[k - n];
        }
      }
    }
  }

  /** What is listed in the order of [AuthoredEdges] is listed in the order of the places. */
  lemma ListedPlaces<R(!new)>(entries: seq<Entry>, keep: Reference -> bool, shows: (AuthoredEdge,
                       R) -> bool, result: seq<R>)
    returns (at: seq<(nat, EdgeKind, nat)>)
    requires ListsInOrder(AuthoredEdges(entries), (a: AuthoredEdge) => keep(a.reference), shows, result)
    ensures ArePlaces(entries, keep, at)
    ensures |at| == |result|
    ensures forall k | 0 <= k < |at| ::
              && IsPlace(entries, at[k])
              && shows(AuthoredEdge(entries[at[k].0].slug, CitedAt(entries, at[k]), at[k].1), result[k])
  {
    var authored := AuthoredEdges(entries);
    var places := AuthoredPlaces(entries);
    var ks :| ListsAt(authored, (a: AuthoredEdge) => keep(a.reference), shows, result, ks);
    at := seq(|ks|, i requires 0 <= i < |ks| => places[ks[i]]);
    forall place | IsPlace(entries, place) && keep(CitedAt(entries, place)) ensures place in at {
      assert place in places;
      var k :| 0 <= k < |places| && places[k] == place;
      assert keep(authored[k].reference);
      assert k in ks;
      var i :| 0 <= i < |ks| && ks[i] == k;
      assert at[i] == place;
    }
  }

  lemma ResolvedEdgesInOrder(authored: seq<AuthoredEdge>, index: map<string, Entry>,
                             keep: AuthoredEdge -> bool,
                             shows: (AuthoredEdge, Edge) -> bool)
    requires forall a :: keep(a) <==> a.reference.LocalReference? && a.reference.text in index
    requires forall a, edge :: shows(a, edge) <==>
               edge.source == a.source && edge.kind == a.kind && LocalReference(edge.reference) == a.reference
    ensures ListsInOrder(authored, keep, shows, ResolvedEdges(authored, index))
  {
    if |authored| == 0 {
      ListsNothing(keep, shows);
    } else {
      ResolvedEdgesInOrder(authored[1..], index, keep, shows);
      ListsOneMore(authored[0], authored[1..], keep, shows, ResolvedEdge(authored[0], index), ResolvedEdges(authored[1..], index));
      assert authored == [authored[0]] + authored[1..];
    }
  }

  lemma PendingEdgesInOrder(authored: seq<AuthoredEdge>, index: map<string, Entry>,
                            keep: AuthoredEdge -> bool,
                            shows: (AuthoredEdge, PendingEdge) -> bool)
    requires forall a :: keep(a) <==> !(a.reference.LocalReference? && a.reference.text in index)
    requires forall a, edge :: shows(a, edge) <==>
               edge.source == a.source && edge.kind == a.kind && edge.reference == a.reference.text
               && edge.reason == (if a.reference.LocalReference? then Unresolved else CrossRegister)
    ensures ListsInOrder(authored, keep, shows, PendingEdges(authored, index))
  {
    if |authored| == 0 {
      ListsNothing(keep, shows);
    } else {
      PendingEdgesInOrder(authored[1..], index, keep, shows);
      ListsOneMore(authored[0], authored[1..], keep, shows, PendingFor(authored[0], index), PendingEdges(authored[1..], index));
      assert authored == [authored[0]] + authored[1..];
    }
  }

  // --- Theorems about building -----------------------------------------------------------------

  ghost predicate LegacyIdsIndexed(entries: seq<Entry>, bySlug: map<string, Entry>) {
    match IndexLegacyIds(entries, bySlug)
    case Err(error) => IsReferenceError(entries, error)
    case Ok(references) => WellNamed(entries) && IsIndex(entries, references)
  }

  /** The index facts that every theorem about [BuildGraph] starts from. */
  lemma IndexSpec(entries: seq<Entry>)
    ensures var slugs := IndexSlugs(entries, map[]);
            if slugs.Ok? then DistinctSlugs(entries) && LegacyIdsIndexed(entries, slugs.value)
            else IsSlugError(entries, slugs.error)
  {
    IndexSlugsSpec([], entries, map[]);
    assert [] + entries == entries;
    var slugs := IndexSlugs(entries, map[]);
    if slugs.Ok? {
      assert entries[0..] == entries;
      IndexLegacyIdsSpec(entries, 0, slugs.value);
      var references := IndexLegacyIds(entries, slugs.value);
      if references.Ok? {
        PartialIndexIsIndex(entries, references.value);
      }
    }
  }

  /**
   * Structure: a built graph keeps its entries, has unique slugs and unambiguous references, and
   * holds exactly the resolved citations as edges and exactly the others as pending edges.
   */
  lemma BuiltGraphIsValid(entries: seq<Entry>, mode: UnresolvedMode)
    requires BuildGraph(entries, mode := mode).Ok?
    ensures var graph := BuildGraph(entries, mode := mode).value;
            && graph.entries == entries
            && Valid(graph)
            && (forall edge :: edge in graph.edges <==> IsAuthoredEdge(entries, edge))
            && (forall edge :: edge in graph.pendingEdges <==> IsAuthoredPending(entries, edge))
            && (mode == FailOnUnresolved ==> forall edge | edge in graph.pendingEdges :: edge.reason == CrossRegister)
  {
    IndexSpec(entries);
    var graph := BuildGraph(entries, mode := mode).value;
    var authored := AuthoredEdges(entries);
    var index := graph.references;
    AuthoredEdgesSpec(entries);
    ResolvedEdgesSpec(authored, index);
    PendingEdgesSpec(authored, index);
    FirstUnresolvedSpec(entries, authored, index, mode);
    forall edge ensures edge in graph.edges <==> IsAuthoredEdge(entries, edge) {
      if edge in graph.edges {
        var a :| a in authored && edge in ResolvedEdge(a, index);
        assert IsAuthored(entries, a);
        assert index[edge.reference] in entries;
      }
      if IsAuthoredEdge(entries, edge) {
        var source, target :| source in entries && target in entries
          && edge.source == source.slug && edge.target == target.slug
          && NamedBy(target, edge.reference)
          && LocalReference(edge.reference) in ReferencesOf(source, edge.kind);
        var a := AuthoredEdge(edge.source, LocalReference(edge.reference), edge.kind);
        assert IsAuthored(entries, a);
        assert edge in ResolvedEdge(a, index);
      }
    }
    forall edge ensures edge in graph.pendingEdges <==> IsAuthoredPending(entries, edge) {
      if edge in graph.pendingEdges {
        var a :| a in authored && edge in PendingFor(a, index);
        assert IsAuthored(entries, a);
      }
      if IsAuthoredPending(entries, edge) {
        var source :| source in entries && edge.source == source.slug
          && match edge.reason
             case CrossRegister => CrossRegisterReference(edge.reference) in ReferencesOf(source, edge.kind)
             case Unresolved =>
               && LocalReference(edge.reference) in ReferencesOf(source, edge.kind)
               && forall e | e in entries :: !NamedBy(e, edge.reference);
        var reference := if edge.reason == CrossRegister
                         then CrossRegisterReference(edge.reference) else LocalReference(edge.reference);
        var a := AuthoredEdge(edge.source, reference, edge.kind);
        assert IsAuthored(entries, a);
        assert edge in PendingFor(a, index);
      }
    }
    if mode == FailOnUnresolved {
      forall edge | edge in graph.pendingEdges ensures edge.reason == CrossRegister {
        var a :| a in authored && edge in PendingFor(a, index);
        assert !NamesNothing(entries, a.reference);
        if edge.reason == Unresolved {
          assert forall e | e in entries :: !NamedBy(e, edge.reference);
        }
      }
    }
  }

  /**
   * [error] cites the first unresolved local reference of a register without duplicates: every
   * local reference at an earlier place names an entry.
   */
  ghost predicate IsReferenceMissing(entries: seq<Entry>, error: GraphError) {
    && error.UnresolvedReference?
    && WellNamed(entries)
    && exists place: (nat, EdgeKind, nat) ::
         && IsPlace(entries, place)
         && entries[place.0].slug == error.source
         && CitedAt(entries, place) == LocalReference(error.reference)
         && NamesNothing(entries, CitedAt(entries, place))
         && forall other: (nat, EdgeKind, nat) | IsPlace(entries, other) && ComesBefore(other, place) ::
              !NamesNothing(entries, CitedAt(entries, other))
  }

  /**
   * Which error wins, and which entries it names: a duplicate slug, else a duplicate reference,
   * else an unresolved reference, and always the first one in register order.
   */
  lemma BuildErrorIsFirst(entries: seq<Entry>, mode: UnresolvedMode)
    requires BuildGraph(entries, mode := mode).Err?
    ensures var error := BuildGraph(entries, mode := mode).error;
            || IsSlugError(entries, error)
            || (DistinctSlugs(entries) && IsReferenceError(entries, error))
            || (mode == FailOnUnresolved && IsReferenceMissing(entries, error))
  {
    IndexSpec(entries);
    var slugs := IndexSlugs(entries, map[]);
    if slugs.Ok? {
      var references := IndexLegacyIds(entries, slugs.value);
      if references.Ok? {
        var authored := AuthoredEdges(entries);
        FirstUnresolvedSpec(entries, authored, references.value, mode);
        var edge := FirstUnresolved(authored, references.value, mode).value;
        var at := AuthoredPlaces(entries);
        var k: nat :| k < |authored| && authored[k] == edge && NamesNothing(entries, edge.reference)
                      && forall i: nat | i < k :: !NamesNothing(entries, authored[i].reference);
        assert IsPlace(entries, at[k]) && CitedAt(entries, at[k]) == edge.reference;
        forall other: (nat, EdgeKind, nat) | IsPlace(entries, other) && ComesBefore(other, at[k])
          ensures !NamesNothing(entries, CitedAt(entries, other))
        {
          assert other in at;
          var i: nat :| i < |at| && at[i] == other;
          assert i < k by {
            if k < i { assert ComesBefore(at[k], at[i]); }
          }
          assert authored[i].reference == CitedAt(entries, other);
        }
      }
    }
  }

  /** Building succeeds exactly for a well named register whose local references all resolve, if they must. */
  lemma BuildSucceedsIff(entries: seq<Entry>, mode: UnresolvedMode)
    ensures BuildGraph(entries, mode := mode).Ok? <==>
            && WellNamed(entries)
            && (mode == KeepUnresolved
                || forall entry, kind, reference | entry in entries && reference in ReferencesOf(entry, kind) ::
                     !NamesNothing(entries, reference))
  {
    IndexSpec(entries);
    if BuildGraph(entries, mode := mode).Ok? {
      AuthoredEdgesSpec(entries);
      FirstUnresolvedSpec(entries, AuthoredEdges(entries), BuildGraph(entries, mode := mode).value.references, mode);
      if mode == FailOnUnresolved {
        forall entry, kind, reference | entry in entries && reference in ReferencesOf(entry, kind)
          ensures !NamesNothing(entries, reference)
        {
          var a := AuthoredEdge(entry.slug, reference, kind);
          assert IsAuthored(entries, a);
          assert a in AuthoredEdges(entries);
        }
      }
    } else {
      BuildErrorIsFirst(entries, mode);
      var error := BuildGraph(entries, mode := mode).error;
      if IsSlugError(entries, error) {
        assert !DistinctSlugs(entries);
      } else if IsReferenceError(entries, error) {
        var j: nat :| j < |entries| && entries[j] == error.second
                      && error.second.legacyId == Some(error.reference)
                      && ((error.first in entries && error.first.slug == error.reference)
                          || exists i: nat :: i < j && entries[i] == error.first
                                              && error.first.legacyId == Some(error.reference));
        assert !FreshLegacyId(entries, j);
      } else {
        var place: (nat, EdgeKind, nat) :| IsPlace(entries, place) && NamesNothing(entries, CitedAt(entries, place));
        assert entries[place.0] in entries && CitedAt(entries, place) in ReferencesOf(entries[place.0], place.1);
      }
    }
  }

  /** Whether [reference] is local and one of [entries] answers to it. */
  ghost predicate NamesAnEntry(entries: seq<Entry>, reference: Reference) {
    reference.LocalReference? && exists e :: e in entries && NamedBy(e, reference.text)
  }

  /**
   * The edges are in authored order, one for each citation that names an entry: [at] gives the
   * place of each.
   */
  lemma EdgesAreInAuthoredOrder(entries: seq<Entry>, mode: UnresolvedMode) returns (at: seq<(nat,
                                EdgeKind, nat)>)
    requires BuildGraph(entries, mode := mode).Ok?
    ensures ArePlaces(entries, reference => NamesAnEntry(entries, reference), at)
    ensures var edges := BuildGraph(entries, mode := mode).value.edges;
            && |edges| == |at|
            && forall k | 0 <= k < |at| ::
                 && IsPlace(entries, at[k])
                 && edges[k].source == entries[at[k].0].slug
                 && edges[k].kind == at[k].1
                 && LocalReference(edges[k].reference) == CitedAt(entries, at[k])
  {
    IndexSpec(entries);
    var index := BuildGraph(entries, mode := mode).value.references;
    var keep := (reference: Reference) => NamesAnEntry(entries, reference);
    var shows := (a: AuthoredEdge, edge: Edge) =>
      edge.source == a.source && edge.kind == a.kind && LocalReference(edge.reference) == a.reference;
    ResolvedEdgesInOrder(AuthoredEdges(entries), index, (a: AuthoredEdge) => keep(a.reference), shows);
    at := ListedPlaces(entries, keep, shows, ResolvedEdges(AuthoredEdges(entries), index));
  }

  /** The pending edges are in authored order, one for each of the other citations. */
  lemma PendingEdgesAreInAuthoredOrder(entries: seq<Entry>,
                                       mode: UnresolvedMode) returns (at: seq<(nat, EdgeKind, nat)>)
    requires BuildGraph(entries, mode := mode).Ok?
    ensures ArePlaces(entries, reference => !NamesAnEntry(entries, reference), at)
    ensures var edges := BuildGraph(entries, mode := mode).value.pendingEdges;
            && |edges| == |at|
            && forall k | 0 <= k < |at| ::
                 && IsPlace(entries, at[k])
                 && edges[k].source == entries[at[k].0].slug
                 && edges[k].kind == at[k].1
                 && edges[k].reference == CitedAt(entries, at[k]).text
                 && edges[k].reason == (if CitedAt(entries, at[k]).LocalReference? then Unresolved else CrossRegister)
  {
    IndexSpec(entries);
    var index := BuildGraph(entries, mode := mode).value.references;
    var keep := (reference: Reference) => !NamesAnEntry(entries, reference);
    var shows := (a: AuthoredEdge, edge: PendingEdge) =>
      edge.source == a.source && edge.kind == a.kind && edge.reference == a.reference.text
      && edge.reason == (if a.reference.LocalReference? then Unresolved else CrossRegister);
    PendingEdgesInOrder(AuthoredEdges(entries), index, (a: AuthoredEdge) => keep(a.reference), shows);
    at := ListedPlaces(entries, keep, shows, PendingEdges(AuthoredEdges(entries), index));
  }

  /** In a valid graph a reference names at most one position, so a slug identifies an entry. */
  lemma ReferencesAreUnambiguous(graph: Graph, i: nat, j: nat, reference: string)
    requires Valid(graph) && i < |graph.entries| && j < |graph.entries|
    requires NamedBy(graph.entries[i], reference) && NamedBy(graph.entries[j], reference)
    ensures i == j
  {
    assert FreshLegacyId(graph.entries, i) && FreshLegacyId(graph.entries, j);
  }

  /** Lookup finds exactly the entry that has the reference as its slug or legacy id. */
  lemma FindEntryFindsNamed(graph: Graph, reference: string)
    requires Valid(graph)
    ensures forall e :: FindEntry(graph, reference) == Some(e) <==> e in graph.entries && NamedBy(e, reference)
  {
  }

  /** The target of an edge is the one entry that its reference names. */
  lemma EdgeTargetIsNamed(graph: Graph, edge: Edge)
    requires Valid(graph) && edge in graph.edges
    ensures exists source :: source in graph.entries && source.slug == edge.source
    ensures FindEntry(graph, edge.reference).Some?
    ensures FindEntry(graph, edge.reference).value in graph.entries
    ensures FindEntry(graph, edge.reference).value.slug == edge.target
    ensures NamedBy(FindEntry(graph, edge.reference).value, edge.reference)
  {
    assert IsAuthoredEdge(graph.entries, edge);
  }

  // --- Theorems about queries ------------------------------------------------------------------

  /** An entry is superseded exactly when a resolved obsoletes edge targets it. */
  lemma SupersededIffObsoleted(graph: Graph, reference: string)
    requires FindEntry(graph, reference).Some?
    ensures ForceOf(graph, reference) == Ok(Superseded)
            <==> exists edge :: edge in graph.edges && edge.kind == Obsoletes
                                && edge.target == FindEntry(graph, reference).value.slug
  {
  }

  /** The filters return exactly the matching edges. [OutgoingFromLists] and its siblings add the order. */
  lemma EdgeFiltersSpec(edges: seq<Edge>, slug: string, kind: Option<EdgeKind>)
    ensures forall e :: e in EdgesFrom(edges, slug, kind) <==> e in edges && e.source == slug && Admits(kind, e.kind)
    ensures forall e :: e in EdgesTo(edges, slug, kind) <==> e in edges && e.target == slug && Admits(kind, e.kind)
  {
    if |edges| > 0 {
      EdgeFiltersSpec(edges[1..], slug, kind);
      assert edges == [edges[0]] + edges[1..];
    }
  }

  lemma PendingFilterSpec(edges: seq<PendingEdge>, slug: string, kind: Option<EdgeKind>)
    ensures forall e :: e in PendingEdgesFrom(edges, slug, kind) <==> e in edges && e.source == slug && Admits(kind, e.kind)
  {
    if |edges| > 0 {
      PendingFilterSpec(edges[1..], slug, kind);
      assert edges == [edges[0]] + edges[1..];
    }
  }

  /** An entry is superseded exactly when [ObsoletedBy] is not empty. */
  lemma SupersededIffObsoletedBy(graph: Graph, reference: string)
    requires FindEntry(graph, reference).Some?
    ensures ObsoletedBy(graph, reference).Ok?
    ensures ForceOf(graph, reference) == Ok(Superseded) <==> ObsoletedBy(graph, reference).value != []
  {
    var slug := FindEntry(graph, reference).value.slug;
    var incoming := EdgesTo(graph.edges, slug, Some(Obsoletes));
    EdgeFiltersSpec(graph.edges, slug, Some(Obsoletes));
    if |incoming| > 0 {
      assert incoming[0] in incoming;
    }
  }

  /** Every query fails in the same way for a reference that names no entry. */
  lemma UnknownReferenceFails(graph: Graph, reference: string, kind: Option<EdgeKind>)
    requires Valid(graph)
    requires forall e | e in graph.entries :: !NamedBy(e, reference)
    ensures FindEntry(graph, reference) == None
    ensures EntryOf(graph, reference) == Err(UnknownReference(reference))
    ensures OutgoingFrom(graph, reference, kind := kind) == Err(UnknownReference(reference))
    ensures IncomingTo(graph, reference, kind := kind) == Err(UnknownReference(reference))
    ensures PendingFrom(graph, reference, kind := kind) == Err(UnknownReference(reference))
    ensures ObsoletedBy(graph, reference) == Err(UnknownReference(reference))
    ensures UpdatedBy(graph, reference) == Err(UnknownReference(reference))
    ensures ForceOf(graph, reference) == Err(UnknownReference(reference))
    ensures IsBinding(graph, reference) == Err(UnknownReference(reference))
  {
  }

  /** [EntryOf] agrees with [FindEntry] on a reference that names an entry. */
  lemma EntryOfFindsNamed(graph: Graph, reference: string)
    requires FindEntry(graph, reference).Some?
    ensures EntryOf(graph, reference) == Ok(FindEntry(graph, reference).value)
  {
  }

  /** One of the resolved obsoletes edges targets the entry [slug]. */
  ghost predicate HasObsoletesEdge(graph: Graph, slug: string) {
    exists edge :: edge in graph.edges && edge.kind == Obsoletes && edge.target == slug
  }

  /** Without an obsoletes edge to it, the declared status alone decides an entry's force. */
  lemma ForceWithoutObsoletesEdge(graph: Graph, reference: string, entry: Entry)
    requires FindEntry(graph, reference) == Some(entry) && !HasObsoletesEdge(graph, entry.slug)
    ensures entry.status == StatusAccepted ==> ForceOf(graph, reference) == Ok(Binding)
    ensures entry.status == StatusSuperseded ==> ForceOf(graph, reference) == Ok(Binding)
    ensures entry.status == StatusDeprecated ==> ForceOf(graph, reference) == Ok(Vacated)
    ensures entry.status == StatusRejected ==> ForceOf(graph, reference) == Ok(Rejected)
    ensures entry.status.StatusUnsupported? ==>
              ForceOf(graph, reference) == Err(UnsupportedStatus(entry.status.text))
  {
  }

  /**
   * An entry binds exactly when it was accepted, even if a cached status says that it was superseded
   * since, and no entry obsoletes it.
   */
  lemma BindsIffAcceptedAndNotObsoleted(graph: Graph, reference: string, entry: Entry)
    requires FindEntry(graph, reference) == Some(entry)
    ensures IsBinding(graph, reference) == Ok(true)
            <==> (entry.status == StatusAccepted || entry.status == StatusSuperseded)
                 && !HasObsoletesEdge(graph, entry.slug)
  {
  }

  /** [IsBinding] says whether the force is [Binding], and fails exactly when there is no force. */
  lemma IsBindingFollowsForce(graph: Graph, reference: string)
    ensures match ForceOf(graph, reference)
            case Ok(force) => IsBinding(graph, reference) == Ok(force == Binding)
            case Err(error) => IsBinding(graph, reference) == Err(error)
  {
  }

  lemma EdgesFromInOrder(edges: seq<Edge>, slug: string, kind: Option<EdgeKind>,
                         keep: Edge -> bool, shows: (Edge, Edge) -> bool)
    requires forall e :: keep(e) <==> e.source == slug && (kind == None || kind == Some(e.kind))
    requires forall e, r :: shows(e, r) <==> r == e
    ensures ListsInOrder(edges, keep, shows, EdgesFrom(edges, slug, kind))
  {
    if |edges| == 0 {
      ListsNothing(keep, shows);
    } else {
      EdgesFromInOrder(edges[1..], slug, kind, keep, shows);
      assert edges == [edges[0]] + edges[1..];
      var shown := if keep(edges[0]) then [edges[0]] else [];
      ListsOneMore(edges[0], edges[1..], keep, shows, shown, EdgesFrom(edges[1..], slug, kind));
      assert EdgesFrom(edges, slug, kind) == shown + EdgesFrom(edges[1..], slug, kind);
    }
  }

  lemma EdgesToInOrder(edges: seq<Edge>, slug: string, kind: Option<EdgeKind>, keep: Edge -> bool,
                       shows: (Edge, Edge) -> bool)
    requires forall e :: keep(e) <==> e.target == slug && (kind == None || kind == Some(e.kind))
    requires forall e, r :: shows(e, r) <==> r == e
    ensures ListsInOrder(edges, keep, shows, EdgesTo(edges, slug, kind))
  {
    if |edges| == 0 {
      ListsNothing(keep, shows);
    } else {
      EdgesToInOrder(edges[1..], slug, kind, keep, shows);
      assert edges == [edges[0]] + edges[1..];
      var shown := if keep(edges[0]) then [edges[0]] else [];
      ListsOneMore(edges[0], edges[1..], keep, shows, shown, EdgesTo(edges[1..], slug, kind));
      assert EdgesTo(edges, slug, kind) == shown + EdgesTo(edges[1..], slug, kind);
    }
  }

  lemma PendingEdgesFromInOrder(edges: seq<PendingEdge>, slug: string, kind: Option<EdgeKind>,
                                keep: PendingEdge -> bool,
                                shows: (PendingEdge, PendingEdge) -> bool)
    requires forall e :: keep(e) <==> e.source == slug && (kind == None || kind == Some(e.kind))
    requires forall e, r :: shows(e, r) <==> r == e
    ensures ListsInOrder(edges, keep, shows, PendingEdgesFrom(edges, slug, kind))
  {
    if |edges| == 0 {
      ListsNothing(keep, shows);
    } else {
      PendingEdgesFromInOrder(edges[1..], slug, kind, keep, shows);
      assert edges == [edges[0]] + edges[1..];
      var shown := if keep(edges[0]) then [edges[0]] else [];
      ListsOneMore(edges[0], edges[1..], keep, shows, shown, PendingEdgesFrom(edges[1..], slug, kind));
      assert PendingEdgesFrom(edges, slug, kind) == shown + PendingEdgesFrom(edges[1..], slug, kind);
    }
  }

  lemma SourcesInOrder(edges: seq<Edge>)
    ensures |Sources(edges)| == |edges|
    ensures forall k | 0 <= k < |edges| :: Sources(edges)[k] == edges[k].source
  {
    if |edges| > 0 {
      SourcesInOrder(edges[1..]);
    }
  }

  /** [OutgoingFrom] lists the edges whose source is the entry, in the order of [Graph.edges]. */
  lemma OutgoingFromLists(graph: Graph, reference: string, entry: Entry, kind: Option<EdgeKind>)
    requires FindEntry(graph, reference) == Some(entry)
    ensures OutgoingFrom(graph, reference, kind := kind).Ok?
    ensures ListsInOrder(graph.edges,
                         (edge: Edge) => edge.source == entry.slug && (kind == None || kind == Some(edge.kind)),
                         (edge: Edge, listed: Edge) => listed == edge,
                         OutgoingFrom(graph, reference, kind := kind).value)
  {
    EdgesFromInOrder(graph.edges, entry.slug, kind,
                     (edge: Edge) => edge.source == entry.slug && (kind == None || kind == Some(edge.kind)),
                     (edge: Edge, listed: Edge) => listed == edge);
  }

  /** [IncomingTo] lists the edges whose target is the entry, in the order of [Graph.edges]. */
  lemma IncomingToLists(graph: Graph, reference: string, entry: Entry, kind: Option<EdgeKind>)
    requires FindEntry(graph, reference) == Some(entry)
    ensures IncomingTo(graph, reference, kind := kind).Ok?
    ensures ListsInOrder(graph.edges,
                         (edge: Edge) => edge.target == entry.slug && (kind == None || kind == Some(edge.kind)),
                         (edge: Edge, listed: Edge) => listed == edge,
                         IncomingTo(graph, reference, kind := kind).value)
  {
    EdgesToInOrder(graph.edges, entry.slug, kind,
                   (edge: Edge) => edge.target == entry.slug && (kind == None || kind == Some(edge.kind)),
                   (edge: Edge, listed: Edge) => listed == edge);
  }

  /** [PendingFrom] lists the pending edges whose source is the entry, in the order of [Graph.pendingEdges]. */
  lemma PendingFromLists(graph: Graph, reference: string, entry: Entry, kind: Option<EdgeKind>)
    requires FindEntry(graph, reference) == Some(entry)
    ensures PendingFrom(graph, reference, kind := kind).Ok?
    ensures ListsInOrder(graph.pendingEdges,
                         (edge: PendingEdge) => edge.source == entry.slug && (kind == None || kind == Some(edge.kind)),
                         (edge: PendingEdge, listed: PendingEdge) => listed == edge,
                         PendingFrom(graph, reference, kind := kind).value)
  {
    PendingEdgesFromInOrder(graph.pendingEdges, entry.slug, kind,
                            (edge: PendingEdge) => edge.source == entry.slug && (kind == None || kind == Some(edge.kind)),
                            (edge: PendingEdge, listed: PendingEdge) => listed == edge);
  }

  lemma IncomingSourcesInOrder(edges: seq<Edge>, slug: string, kind: EdgeKind, keep: Edge -> bool,
                               shows: (Edge, string) -> bool)
    requires forall e :: keep(e) <==> e.kind == kind && e.target == slug
    requires forall e, r :: shows(e, r) <==> r == e.source
    ensures ListsInOrder(edges, keep, shows, Sources(EdgesTo(edges, slug, Some(kind))))
  {
    var same := (edge: Edge, listed: Edge) => listed == edge;
    var incoming := EdgesTo(edges, slug, Some(kind));
    EdgesToInOrder(edges, slug, Some(kind), keep, same);
    SourcesInOrder(incoming);
    var at :| ListsAt(edges, keep, same, incoming, at);
    assert ListsAt(edges, keep, shows, Sources(incoming), at);
  }

  /** [ObsoletedBy] lists the source of each obsoletes edge to the entry, in the order of [Graph.edges]. */
  lemma ObsoletedByLists(graph: Graph, reference: string, entry: Entry)
    requires FindEntry(graph, reference) == Some(entry)
    ensures ObsoletedBy(graph, reference).Ok?
    ensures ListsInOrder(graph.edges,
                         (edge: Edge) => edge.kind == Obsoletes && edge.target == entry.slug,
                         (edge: Edge, slug: string) => slug == edge.source,
                         ObsoletedBy(graph, reference).value)
  {
    IncomingSourcesInOrder(graph.edges, entry.slug, Obsoletes,
                           (edge: Edge) => edge.kind == Obsoletes && edge.target == entry.slug,
                           (edge: Edge, slug: string) => slug == edge.source);
  }

  /** [UpdatedBy] lists the source of each updates edge to the entry, in the order of [Graph.edges]. */
  lemma UpdatedByLists(graph: Graph, reference: string, entry: Entry)
    requires FindEntry(graph, reference) == Some(entry)
    ensures UpdatedBy(graph, reference).Ok?
    ensures ListsInOrder(graph.edges,
                         (edge: Edge) => edge.kind == Updates && edge.target == entry.slug,
                         (edge: Edge, slug: string) => slug == edge.source,
                         UpdatedBy(graph, reference).value)
  {
    IncomingSourcesInOrder(graph.edges, entry.slug, Updates,
                           (edge: Edge) => edge.kind == Updates && edge.target == entry.slug,
                           (edge: Edge, slug: string) => slug == edge.source);
  }

  // --- Walks -----------------------------------------------------------------------------------

  /** [walk] visits its slugs by one or more of [steps]. */
  ghost predicate IsWalk(steps: set<(string, string)>, walk: seq<string>) {
    |walk| >= 2 && forall i | 0 <= i < |walk| - 1 :: (walk[i], walk[i + 1]) in steps
  }

  ghost predicate WalkBetween(steps: set<(string, string)>, walk: seq<string>, from: string, to: string) {
    IsWalk(steps, walk) && walk[0] == from && walk[|walk| - 1] == to
  }

  /** One or more of [steps] lead from [from] to [to]. */
  ghost predicate Reaches(steps: set<(string, string)>, from: string, to: string) {
    exists walk :: WalkBetween(steps, walk, from, to)
  }

  /** The entry [slug] obsoletes itself through one or more resolved obsoletes edges. */
  ghost predicate OnObsoletesCycle(graph: Graph, slug: string) {
    Reaches(ObsoletesSteps(graph.edges), slug, slug)
  }

  lemma StepReaches(steps: set<(string, string)>, a: string, b: string)
    requires (a, b) in steps
    ensures Reaches(steps, a, b)
  {
    assert WalkBetween(steps, [a, b], a, b);
  }

  lemma ReachesTransitive(steps: set<(string, string)>, a: string, b: string, c: string)
    requires Reaches(steps, a, b) && Reaches(steps, b, c)
    ensures Reaches(steps, a, c)
  {
    var p :| WalkBetween(steps, p, a, b);
    var q :| WalkBetween(steps, q, b, c);
    var walk := p + q[1..];
    forall i | 0 <= i < |walk| - 1 ensures (walk[i], walk[i + 1]) in steps {
      if i < |p| - 1 {
        assert walk[i] == p[i] && walk[i + 1] == p[i + 1];
      } else {
        var k := i - (|p| - 1);
        assert walk[i] == q[k] && walk[i + 1] == q[k + 1];
      }
    }
    assert WalkBetween(steps, walk, a, c);
  }

  /** Obsoleted-by steps are obsoletes steps walked backwards. */
  lemma ReachesReversed(edges: seq<Edge>, a: string, b: string)
    ensures Reaches(ObsoletesSteps(edges), a, b) <==> Reaches(ObsoletedBySteps(edges), b, a)
  {
    StepsAreReversed(edges);
    if Reaches(ObsoletesSteps(edges), a, b) {
      ReverseWalk(ObsoletesSteps(edges), ObsoletedBySteps(edges), a, b);
    }
    if Reaches(ObsoletedBySteps(edges), b, a) {
      ReverseWalk(ObsoletedBySteps(edges), ObsoletesSteps(edges), b, a);
    }
  }

  lemma StepsAreReversed(edges: seq<Edge>)
    ensures forall x, y :: (x, y) in ObsoletesSteps(edges) <==> (y, x) in ObsoletedBySteps(edges)
  {
    forall x, y ensures (x, y) in ObsoletesSteps(edges) <==> (y, x) in ObsoletedBySteps(edges) {
      if (x, y) in ObsoletesSteps(edges) {
        var edge :| edge in edges && edge.kind == Obsoletes && (x, y) == (edge.source, edge.target);
        assert (y, x) == (edge.target, edge.source);
      }
      if (y, x) in ObsoletedBySteps(edges) {
        var edge :| edge in edges && edge.kind == Obsoletes && (y, x) == (edge.target, edge.source);
        assert (x, y) == (edge.source, edge.target);
      }
    }
  }

  lemma ReverseWalk(steps: set<(string, string)>, reversed: set<(string, string)>, a: string, b: string)
    requires forall x, y :: (x, y) in steps ==> (y, x) in reversed
    requires Reaches(steps, a, b)
    ensures Reaches(reversed, b, a)
  {
    var walk :| WalkBetween(steps, walk, a, b);
    var n := |walk|;
    var back := seq(n, i requires 0 <= i < n => walk[n - 1 - i]);
    forall i | 0 <= i < |back| - 1 ensures (back[i], back[i + 1]) in reversed {
      var k := n - 2 - i;
      assert (walk[k], walk[k + 1]) in steps;
      assert back[i] == walk[k + 1] && back[i + 1] == walk[k];
    }
    assert WalkBetween(reversed, back, b, a);
  }

  /** Every slug that one or more of [steps] lead to from [slug]. */
  ghost function ReachableFrom(steps: set<(string, string)>, slug: string): set<string> {
    Closure(steps, Next(steps, {slug}), {})
  }

  /** Every slug that one of [steps] leads to from a member of [slugs]. */
  ghost function Next(steps: set<(string, string)>, slugs: set<string>): set<string>
    ensures Next(steps, slugs) <= Ends(steps)
  {
    set step <- steps | step.0 in slugs :: step.1
  }

  /** [seen], [frontier], and everything that [steps] lead to from [frontier], one level at a time. */
  ghost function Closure(steps: set<(string, string)>, frontier: set<string>, seen: set<string>): set<string>
    decreases Ends(steps) + frontier - seen
  {
    if frontier <= seen then seen
    else Closure(steps, Next(steps, frontier - seen), seen + frontier)
  }

  lemma ClosureIsSound(steps: set<(string, string)>, origin: string, frontier: set<string>, seen: set<string>)
    requires forall s | s in frontier + seen :: Reaches(steps, origin, s)
    ensures forall s | s in Closure(steps, frontier, seen) :: Reaches(steps, origin, s)
    decreases Ends(steps) + frontier - seen
  {
    if !(frontier <= seen) {
      var next := Next(steps, frontier - seen);
      forall s | s in next ensures Reaches(steps, origin, s) {
        var step :| step in steps && step.0 in frontier - seen && step.1 == s;
        assert step == (step.0, s);
        StepReaches(steps, step.0, s);
        ReachesTransitive(steps, origin, step.0, s);
      }
      ClosureIsSound(steps, origin, next, seen + frontier);
    }
  }

  lemma ClosureIsClosed(steps: set<(string, string)>, frontier: set<string>, seen: set<string>)
    requires Next(steps, seen) <= seen + frontier
    ensures seen + frontier <= Closure(steps, frontier, seen)
    ensures Next(steps, Closure(steps, frontier, seen)) <= Closure(steps, frontier, seen)
    decreases Ends(steps) + frontier - seen
  {
    if !(frontier <= seen) {
      var next := Next(steps, frontier - seen);
      forall s | s in Next(steps, seen + frontier) ensures s in seen + frontier + next {
        var step :| step in steps && step.0 in seen + frontier && step.1 == s;
        if step.0 in seen {
          assert s in Next(steps, seen);
        }
      }
      ClosureIsClosed(steps, next, seen + frontier);
    }
  }

  /** [ReachableFrom] computes [Reaches]. */
  lemma ReachableIffReaches(steps: set<(string, string)>, a: string, b: string)
    ensures b in ReachableFrom(steps, a) <==> Reaches(steps, a, b)
  {
    var first := Next(steps, {a});
    var all := ReachableFrom(steps, a);
    forall s | s in first ensures Reaches(steps, a, s) {
      var step :| step in steps && step.0 in {a} && step.1 == s;
      assert step == (a, s);
      StepReaches(steps, a, s);
    }
    ClosureIsSound(steps, a, first, {});
    ClosureIsClosed(steps, first, {});
    if Reaches(steps, a, b) {
      var walk :| WalkBetween(steps, walk, a, b);
      var i := 1;
      assert (walk[0], walk[1]) in steps;
      while i < |walk| - 1
        invariant 1 <= i < |walk|
        invariant walk[i] in all
      {
        assert (walk[i], walk[i + 1]) in steps;
        assert walk[i + 1] in Next(steps, all);
        i := i + 1;
      }
    }
  }

  // --- The search for cycles -------------------------------------------------------------------

  /** Whether [a] is [b] or [steps] lead from [a] to [b]. */
  ghost predicate Leads(steps: set<(string, string)>, a: string, b: string) {
    a == b || Reaches(steps, a, b)
  }

  lemma LeadsOn(steps: set<(string, string)>, a: string, b: string, c: string)
    requires Leads(steps, a, b) && Leads(steps, b, c)
    ensures Leads(steps, a, c)
    ensures Reaches(steps, a, b) || Reaches(steps, b, c) ==> Reaches(steps, a, c)
  {
    if Reaches(steps, a, b) && Reaches(steps, b, c) {
      ReachesTransitive(steps, a, b, c);
    }
  }

  /** No step leaves [slugs]. */
  ghost predicate IsClosed(steps: set<(string, string)>, slugs: set<string>) {
    forall a, b | a in slugs && (a, b) in steps :: b in slugs
  }

  lemma ClosedHoldsReachable(steps: set<(string, string)>, slugs: set<string>, a: string, b: string)
    requires IsClosed(steps, slugs) && a in slugs && Reaches(steps, a, b)
    ensures b in slugs
  {
    var walk :| WalkBetween(steps, walk, a, b);
    var i := 0;
    while i < |walk| - 1
      invariant 0 <= i < |walk| && walk[i] in slugs
    {
      assert (walk[i], walk[i + 1]) in steps;
      i := i + 1;
    }
  }

  /** [cycle] is exactly the slugs that lead to each of its members and back. */
  ghost predicate IsCycle(steps: set<(string, string)>, cycle: set<string>) {
    && cycle != {}
    && forall a, b | a in cycle :: b in cycle <==> Reaches(steps, a, b) && Reaches(steps, b, a)
  }

  /** What the search knows about the slugs it is done with. */
  ghost predicate IsSearched(steps: set<(string, string)>, done: set<string>, found: seq<set<string>>) {
    && IsClosed(steps, done)
    && (forall cycle | cycle in found :: IsCycle(steps, cycle))
    && (forall s | s in done && Reaches(steps, s, s) :: exists cycle :: cycle in found && s in cycle)
  }

  /** What the search knows about a stop: [later] holds the members of the stops after it. */
  ghost predicate IsStop(steps: set<(string, string)>, done: set<string>, later: set<string>,
                         members: set<string>, cyclic: bool, pending: seq<string>)
  {
    && members != {} && members !! done
    && (forall a, b | a in members && b in members :: Leads(steps, a, b))
    && (cyclic ==> forall a | a in members :: Reaches(steps, a, a))
    && (forall p | p in pending :: exists a :: a in members && (a, p) in steps)
    && (forall a, b | a in members && (a, b) in steps ::
          b in pending || b in done || b in later || (cyclic && b in members))
  }

  /** Each member of the last stop of [trail] leads to each of [slugs]. */
  ghost predicate IsBefore(steps: set<(string, string)>, trail: Trail, slugs: set<string>) {
    trail.TrailStop? ==> forall a, b | a in trail.members && b in slugs :: Leads(steps, a, b)
  }

  ghost predicate IsTrail(steps: set<(string, string)>, done: set<string>, later: set<string>, trail: Trail)
    decreases trail
  {
    match trail
    case TrailStart => true
    case TrailStop(members, cyclic, pending, before) =>
      && IsStop(steps, done, later, members, cyclic, pending)
      && members !! OnTrail(before)
      && IsBefore(steps, before, members)
      && IsTrail(steps, done, later + members, before)
  }

  /** The search may move slugs from the end of the trail to the ones it is done with. */
  lemma TrailStays(steps: set<(string, string)>, done: set<string>, later: set<string>,
                   done': set<string>, later': set<string>, trail: Trail)
    requires IsTrail(steps, done, later, trail)
    requires done + later <= done' + later' && done' !! OnTrail(trail)
    ensures IsTrail(steps, done', later', trail)
    decreases trail
  {
    if trail.TrailStop? {
      TrailStays(steps, done, later + trail.members, done', later' + trail.members, trail.before);
    }
  }

  lemma TrailIsNotDone(steps: set<(string, string)>, done: set<string>, later: set<string>, trail: Trail)
    requires IsTrail(steps, done, later, trail)
    ensures done !! OnTrail(trail)
    decreases trail
  {
    if trail.TrailStop? {
      TrailIsNotDone(steps, done, later + trail.members, trail.before);
    }
  }

  /** Coming back to a stop of the trail joins it and all later ones into one stop that is a cycle. */
  lemma ClosedAtSpec(steps: set<(string, string)>, done: set<string>, trail: Trail, slug: string)
    requires trail.TrailStop? && slug in OnTrail(trail)
    requires var TrailStop(members, _, pending, before) := trail;
             && members != {} && members !! done && members !! OnTrail(before)
             && (forall a | a in members :: Reaches(steps, a, slug))
             && (slug in members ==> forall b | b in members :: Leads(steps, slug, b))
             && (forall p | p in pending :: exists a :: a in members && (a, p) in steps)
             && (forall a, b | a in members && (a, b) in steps ::
                   b == slug || b in pending || b in done || b in members)
             && IsBefore(steps, before, members)
             && IsTrail(steps, done, members, before)
    ensures IsTrail(steps, done, {}, ClosedAt(trail, slug))
    decreases Length(trail)
  {
    var TrailStop(members, _, pending, before) := trail;
    if slug in members {
      forall a, b | a in members && b in members ensures Reaches(steps, a, b) {
        LeadsOn(steps, a, slug, b);
      }
      assert {} + members == members;
    } else {
      var TrailStop(others, cyclic, more, start) := before;
      var joined := Joined(members, pending, before);
      var all := others + members;
      assert joined == TrailStop(all, cyclic, pending + more, start);
      forall a | a in all ensures Reaches(steps, a, slug) {
        if a in others {
          var b :| b in members;
          LeadsOn(steps, a, b, slug);
        }
      }
      forall p | p in pending + more ensures exists a :: a in all && (a, p) in steps {
        if p in pending {
          var a :| a in members && (a, p) in steps;
          assert a in all;
        } else {
          var a :| a in others && (a, p) in steps;
          assert a in all;
        }
      }
      if start.TrailStop? {
        forall a, b | a in start.members && b in all ensures Leads(steps, a, b) {
          if b in members {
            var m :| m in others;
            LeadsOn(steps, a, m, b);
          }
        }
      }
      assert members + others == all;
      ClosedAtSpec(steps, done, joined, slug);
    }
  }

  /** A stop with nothing pending has all entries of its cycle, or its one entry is on none. */
  lemma StopIsDone(steps: set<(string, string)>, done: set<string>, found: seq<set<string>>,
                   members: set<string>, cyclic: bool)
    requires IsSearched(steps, done, found)
    requires IsStop(steps, done, {}, members, cyclic, [])
    ensures IsSearched(steps, done + members, if cyclic then found + [members] else found)
  {
    var all := done + members;
    var found' := if cyclic then found + [members] else found;
    assert IsClosed(steps, all);
    forall a, b | a in members && Reaches(steps, a, b) && Reaches(steps, b, a) ensures b in members {
      ClosedHoldsReachable(steps, all, a, b);
      if b in done {
        ClosedHoldsReachable(steps, done, b, a);
      }
    }
    if cyclic {
      forall a, b | a in members ensures b in members <==> Reaches(steps, a, b) && Reaches(steps, b, a) {
        assert Leads(steps, a, b) || b !in members;
      }
      assert IsCycle(steps, members);
      assert members in found';
    } else {
      forall s | s in members ensures !Reaches(steps, s, s) {
        if Reaches(steps, s, s) {
          var walk :| WalkBetween(steps, walk, s, s);
          assert (walk[0], walk[1]) in steps;
          assert walk[1] in done;
          if |walk| > 2 {
            assert WalkBetween(steps, walk[1..], walk[1], s);
            ClosedHoldsReachable(steps, done, walk[1], s);
          }
        }
      }
    }
    forall s | s in all && Reaches(steps, s, s) ensures exists cycle :: cycle in found' && s in cycle {
      if s in done {
        var cycle :| cycle in found && s in cycle;
        assert cycle in found';
      } else {
        assert members in found';
      }
    }
  }

  /** [slug] is a member of one of [cycles]. */
  ghost predicate IsInOne(cycles: seq<set<string>>, slug: string) {
    exists cycle :: cycle in cycles && slug in cycle
  }

  /** The search finds whole cycles only, and every one that it can reach. */
  lemma CyclesFromSpec(edges: seq<Edge>, starts: seq<Entry>, trail: Trail, done: set<string>,
                       found: seq<set<string>>)
    requires IsSearched(ObsoletesSteps(edges), done, found)
    requires IsTrail(ObsoletesSteps(edges), done, {}, trail)
    ensures var steps := ObsoletesSteps(edges);
            var cycles := CyclesFrom(edges, starts, trail, done, found);
            && (forall cycle | cycle in cycles :: IsCycle(steps, cycle))
            && (forall s | (s in done || s in OnTrail(trail) || HasSlug(starts, s)) && Reaches(steps, s, s) ::
                  IsInOne(cycles, s))
    decreases Unvisited(edges, starts, trail, done), PendingCount(trail), |starts| + Length(trail)
  {
    var steps := ObsoletesSteps(edges);
    match trail
    case TrailStart =>
      if |starts| > 0 {
        var slug := starts[0].slug;
        forall s | HasSlug(starts, s) ensures s == slug || HasSlug(starts[1..], s) {
          var e :| e in starts && e.slug == s;
          assert e == starts[0] || e in starts[1..];
        }
        if slug in done {
          CyclesFromSpec(edges, starts[1..], TrailStart, done, found);
        } else {
          CyclesFromSpec(edges, starts[1..], StopAt(edges, slug, TrailStart), done, found);
        }
      }
    case TrailStop(members, cyclic, pending, before) =>
      assert IsStop(steps, done, {}, members, cyclic, pending);
      TrailIsNotDone(steps, done, {} + members, before);
      if |pending| == 0 {
        assert pending == [];
        StopIsDone(steps, done, found, members, cyclic);
        TrailStays(steps, done, {} + members, done + members, {}, before);
        CyclesFromSpec(edges, starts, before, done + members, if cyclic then found + [members] else found);
      } else {
        var slug := pending[0];
        var rest := TrailStop(members, cyclic, pending[1..], before);
        assert pending == [slug] + pending[1..];
        assert slug in pending;
        forall p | p in pending[1..] ensures exists a :: a in members && (a, p) in steps {
          assert p in pending;
        }
        var from :| from in members && (from, slug) in steps;
        StepReaches(steps, from, slug);
        forall a | a in members ensures Reaches(steps, a, slug) {
          LeadsOn(steps, a, from, slug);
        }
        if slug in done {
          CyclesFromSpec(edges, starts, rest, done, found);
        } else if IsOnTrail(rest, slug) {
          assert {} + members == members;
          ClosedAtSpec(steps, done, rest, slug);
          CyclesFromSpec(edges, starts, ClosedAt(rest, slug), done, found);
        } else {
          TrailStays(steps, done, {} + members, done, {slug} + members, before);
          assert {} + {slug} + members == {slug} + members;
          CyclesFromSpec(edges, starts, StopAt(edges, slug, rest), done, found);
        }
      }
  }

  // --- The order of the reports ----------------------------------------------------------------

  /** An entry [a] stands before an entry [b] in the register. */
  ghost predicate StandsBefore(entries: seq<Entry>, a: string, b: string) {
    exists i, j :: 0 <= i < j < |entries| && entries[i].slug == a && entries[j].slug == b
  }

  ghost predicate InRegisterOrder(entries: seq<Entry>, slugs: seq<string>) {
    forall i, j | 0 <= i < j < |slugs| :: StandsBefore(entries, slugs[i], slugs[j])
  }

  lemma SlugsInSpec(entries: seq<Entry>, slugs: set<string>)
    ensures forall s :: s in SlugsIn(entries, slugs) <==> HasSlug(entries, s) && s in slugs
    ensures InRegisterOrder(entries, SlugsIn(entries, slugs))
  {
    if |entries| > 0 {
      var rest := entries[1..];
      SlugsInSpec(rest, slugs);
      assert entries == [entries[0]] + rest;
      forall s ensures HasSlug(entries, s) <==> s == entries[0].slug || HasSlug(rest, s) {
        assert entries[0] in entries;
        if HasSlug(rest, s) {
          var e :| e in rest && e.slug == s;
          assert e in entries;
        }
      }
      var result := SlugsIn(entries, slugs);
      var others := SlugsIn(rest, slugs);
      forall a, b | StandsBefore(rest, a, b) ensures StandsBefore(entries, a, b) {
        var i, j :| 0 <= i < j < |rest| && rest[i].slug == a && rest[j].slug == b;
        assert entries[i + 1].slug == a && entries[j + 1].slug == b;
      }
      forall i, j | 0 <= i < j < |result| ensures StandsBefore(entries, result[i], result[j]) {
        if entries[0].slug in slugs {
          assert result == [entries[0].slug] + others;
          if i == 0 {
            assert others[j - 1] in others;
            var e :| e in rest && e.slug == result[j];
            var k :| 0 <= k < |rest| && rest[k] == e;
            assert entries[0].slug == result[0] && entries[k + 1].slug == result[j];
          } else {
            assert StandsBefore(rest, others[i - 1], others[j - 1]);
          }
        }
      }
    }
  }

  lemma SlugsInStartsAt(entries: seq<Entry>, slugs: set<string>, n: nat)
    requires n < |entries| && entries[n].slug in slugs
    requires forall i | 0 <= i < n :: entries[i].slug !in slugs
    ensures |SlugsIn(entries, slugs)| > 0 && SlugsIn(entries, slugs)[0] == entries[n].slug
  {
    if n > 0 {
      SlugsInStartsAt(entries[1..], slugs, n - 1);
    }
  }

  /** Entries in front that are not in [slugs] make no difference. */
  lemma SlugsInSkips(entries: seq<Entry>, slugs: set<string>, n: nat)
    requires n <= |entries|
    requires forall i | 0 <= i < n :: entries[i].slug !in slugs
    ensures SlugsIn(entries[n..], slugs) == SlugsIn(entries, slugs)
  {
    if n > 0 {
      SlugsInSkips(entries[1..], slugs, n - 1);
      assert entries[1..][n - 1..] == entries[n..];
    } else {
      assert entries[0..] == entries;
    }
  }

  lemma CycleWithSpec(cycles: seq<set<string>>, slug: string)
    ensures match CycleWith(cycles, slug)
            case Some(cycle) => cycle in cycles && slug in cycle
            case None => !IsInOne(cycles, slug)
  {
    if |cycles| > 0 {
      CycleWithSpec(cycles[1..], slug);
      assert cycles == [cycles[0]] + cycles[1..];
    }
  }

  /** [report] lists one of [cycles], and nothing of it was reported before. */
  ghost predicate IsReportOf(entries: seq<Entry>, cycles: seq<set<string>>, reported: set<string>,
                             report: ObsoletesCycle) {
    exists cycle :: cycle in cycles && cycle !! reported && report.members == SlugsIn(entries, cycle)
  }

  ghost predicate StandsFrom(entries: seq<Entry>, n: nat, slug: string) {
    exists i :: n <= i < |entries| && entries[i].slug == slug
  }

  /** Each report comes once, and the reports are in the order of their first members. */
  ghost predicate AreInOrder(entries: seq<Entry>, reports: seq<ObsoletesCycle>) {
    && (forall report | report in reports :: |report.members| > 0)
    && (forall i, j | 0 <= i < j < |reports| :: StandsBefore(entries, reports[i].members[0], reports[j].members[0]))
    && (forall i, j, m | 0 <= i < j < |reports| && m in reports[i].members :: m !in reports[j].members)
  }

  lemma CyclesInOrderSpec(entries: seq<Entry>, n: nat, steps: set<(string, string)>,
                          cycles: seq<set<string>>, reported: set<string>)
    requires n <= |entries|
    requires forall cycle | cycle in cycles :: IsCycle(steps, cycle)
    requires forall cycle | cycle in cycles :: cycle <= reported || cycle !! reported
    requires forall i | 0 <= i < n && IsInOne(cycles, entries[i].slug) :: entries[i].slug in reported
    ensures var reports := CyclesInOrder(entries[n..], cycles, reported);
            && (forall report | report in reports :: IsReportOf(entries, cycles, reported, report))
            && (forall i | n <= i < |entries| && IsInOne(cycles, entries[i].slug) && entries[i].slug !in reported ::
                  exists report :: report in reports && entries[i].slug in report.members)
            && AreInOrder(entries, reports)
            && (forall report | report in reports :: StandsFrom(entries, n, report.members[0]))
    decreases |entries| - n
  {
    if n < |entries| {
      var slug := entries[n].slug;
      var found := CycleWith(cycles, slug);
      assert entries[n..][0] == entries[n] && entries[n..][1..] == entries[n + 1..];
      CycleWithSpec(cycles, slug);
      if slug in reported || found.None? {
        CyclesInOrderSpec(entries, n + 1, steps, cycles, reported);
      } else {
        var cycle := found.value;
        var reported' := reported + cycle;
        forall other | other in cycles ensures other <= reported' || other !! reported' {
          if m :| m in other && m in cycle {
            forall x ensures x in other <==> x in cycle {
              CyclesMeet(steps, other, cycle, m, x);
            }
          }
        }
        forall i | 0 <= i < n ensures entries[i].slug !in cycle {
          if entries[i].slug in cycle {
            assert IsInOne(cycles, entries[i].slug);
          }
        }
        CyclesInOrderSpec(entries, n + 1, steps, cycles, reported');
        SlugsInStartsAt(entries, cycle, n);
        SlugsInSkips(entries, cycle, n);
        SlugsInSpec(entries, cycle);
        var head := ObsoletesCycle(SlugsIn(entries, cycle));
        var others := CyclesInOrder(entries[n + 1..], cycles, reported');
        var reports := CyclesInOrder(entries[n..], cycles, reported);
        assert reports == [head] + others;
        assert IsReportOf(entries, cycles, reported, head);
        forall report | report in others
          ensures IsReportOf(entries, cycles, reported, report)
          ensures StandsBefore(entries, slug, report.members[0]) && StandsFrom(entries, n, report.members[0])
          ensures forall m | m in head.members :: m !in report.members
        {
          var other :| other in cycles && other !! reported' && report.members == SlugsIn(entries, other);
          SlugsInSpec(entries, other);
          var i :| n + 1 <= i < |entries| && entries[i].slug == report.members[0];
        }
        forall i | n <= i < |entries| && IsInOne(cycles, entries[i].slug) && entries[i].slug !in reported
          ensures exists report :: report in reports && entries[i].slug in report.members
        {
          if entries[i].slug in cycle {
            assert HasSlug(entries, entries[i].slug);
            assert head in reports;
          } else {
            var report :| report in others && entries[i].slug in report.members;
            assert report in reports;
          }
        }
        forall i, j | 0 <= i < j < |reports|
          ensures StandsBefore(entries, reports[i].members[0], reports[j].members[0])
          ensures forall m | m in reports[i].members :: m !in reports[j].members
        {
          assert reports[j] == others[j - 1];
          if i > 0 { assert reports[i] == others[i - 1]; }
        }
      }
    }
  }

  /** Two cycles that share the member [m] have the same members. */
  lemma CyclesMeet(steps: set<(string, string)>, a: set<string>, b: set<string>, m: string, x: string)
    requires IsCycle(steps, a) && IsCycle(steps, b) && m in a && m in b
    ensures x in a <==> x in b
  {
  }

  // --- Theorems about cycles -------------------------------------------------------------------

  /** One of the reported cycles has the member [slug]. */
  ghost predicate IsReported(graph: Graph, slug: string) {
    exists cycle :: cycle in ObsoletesCycles(graph) && slug in cycle.members
  }

  ghost predicate HasSlug(entries: seq<Entry>, slug: string) {
    exists e :: e in entries && e.slug == slug
  }

  /** The entry [member] obsoletes and is obsoleted by [slug], each through one or more edges. */
  ghost predicate SharesCycle(graph: Graph, slug: string, member: string) {
    && HasSlug(graph.entries, member)
    && Reaches(ObsoletesSteps(graph.edges), slug, member)
    && Reaches(ObsoletesSteps(graph.edges), member, slug)
  }

  lemma ObsoletesCyclesSpec(graph: Graph)
    ensures var reports := ObsoletesCycles(graph);
            && (forall slug :: IsReported(graph, slug) <==> HasSlug(graph.entries, slug) && OnObsoletesCycle(graph, slug))
            && (forall report, slug, m | report in reports && slug in report.members ::
                  m in report.members <==> SharesCycle(graph, slug, m))
            && (forall report | report in reports :: InRegisterOrder(graph.entries, report.members))
            && AreInOrder(graph.entries, reports)
  {
    var entries := graph.entries;
    var steps := ObsoletesSteps(graph.edges);
    var cycles := CyclesFrom(graph.edges, entries, TrailStart, {}, []);
    var reports := ObsoletesCycles(graph);
    CyclesFromSpec(graph.edges, entries, TrailStart, {}, []);
    assert entries[0..] == entries;
    CyclesInOrderSpec(entries, 0, steps, cycles, {});
    forall report | report in reports
      ensures InRegisterOrder(entries, report.members)
      ensures forall slug, m | slug in report.members :: m in report.members <==> SharesCycle(graph, slug, m)
      ensures forall slug | slug in report.members :: HasSlug(entries, slug) && OnObsoletesCycle(graph, slug)
    {
      var cycle :| cycle in cycles && cycle !! {} && report.members == SlugsIn(entries, cycle);
      SlugsInSpec(entries, cycle);
    }
    forall slug | HasSlug(entries, slug) && OnObsoletesCycle(graph, slug) ensures IsReported(graph, slug) {
      var e :| e in entries && e.slug == slug;
      var i :| 0 <= i < |entries| && entries[i] == e;
      assert IsInOne(cycles, entries[i].slug);
    }
  }

  /** The check is sound and complete: it reports exactly the entries on an obsoletes cycle. */
  lemma ReportedIffOnCycle(graph: Graph, slug: string)
    ensures IsReported(graph, slug) <==> HasSlug(graph.entries, slug) && OnObsoletesCycle(graph, slug)
  {
    ObsoletesCyclesSpec(graph);
  }

  /** Each reported cycle has exactly the entries that lie on a common cycle with any one of its members. */
  lemma CycleNamesItsMembers(graph: Graph, cycle: ObsoletesCycle, slug: string, member: string)
    requires cycle in ObsoletesCycles(graph) && slug in cycle.members
    ensures member in cycle.members <==> SharesCycle(graph, slug, member)
  {
    ObsoletesCyclesSpec(graph);
  }

  /**
   * The members of a cycle are in register order, the cycles are in the register order of their
   * first members, no cycle is empty, and no entry is in two.
   */
  lemma CyclesAreInRegisterOrder(graph: Graph)
    ensures var cycles := ObsoletesCycles(graph);
            && (forall cycle | cycle in cycles ::
                  |cycle.members| > 0 && InRegisterOrder(graph.entries, cycle.members))
            && (forall i, j | 0 <= i < j < |cycles| ::
                  StandsBefore(graph.entries, cycles[i].members[0], cycles[j].members[0]))
            && (forall i, j, m | 0 <= i < j < |cycles| && m in cycles[i].members :: m !in cycles[j].members)
  {
    ObsoletesCyclesSpec(graph);
  }

  /** In a valid graph everything on a cycle is an entry, so nothing on a cycle goes unreported. */
  lemma CycleIsReported(graph: Graph, slug: string)
    requires Valid(graph) && OnObsoletesCycle(graph, slug)
    ensures IsReported(graph, slug)
  {
    var walk :| WalkBetween(ObsoletesSteps(graph.edges), walk, slug, slug);
    assert (walk[0], walk[1]) in ObsoletesSteps(graph.edges);
    var edge :| edge in graph.edges && edge.kind == Obsoletes && (walk[0], walk[1]) == (edge.source, edge.target);
    assert IsAuthoredEdge(graph.entries, edge);
    assert HasSlug(graph.entries, slug);
    ReportedIffOnCycle(graph, slug);
  }

  /** Two entries that obsolete each other are both reported, and in the same cycle. */
  lemma MutualObsoletesAreReported(graph: Graph, a: string, b: string, cycle: ObsoletesCycle)
    requires Valid(graph)
    requires (a, b) in ObsoletesSteps(graph.edges) && (b, a) in ObsoletesSteps(graph.edges)
    ensures IsReported(graph, a) && IsReported(graph, b)
    ensures cycle in ObsoletesCycles(graph) ==> (a in cycle.members <==> b in cycle.members)
  {
    var steps := ObsoletesSteps(graph.edges);
    StepReaches(steps, a, b);
    StepReaches(steps, b, a);
    ReachesTransitive(steps, a, b, a);
    ReachesTransitive(steps, b, a, b);
    CycleIsReported(graph, a);
    CycleIsReported(graph, b);
    ReportedIffOnCycle(graph, a);
    ReportedIffOnCycle(graph, b);
    if cycle in ObsoletesCycles(graph) {
      if a in cycle.members { CycleNamesItsMembers(graph, cycle, a, b); }
      if b in cycle.members { CycleNamesItsMembers(graph, cycle, b, a); }
    }
  }

  /** An entry that obsoletes itself is reported. */
  lemma SelfObsoletesIsReported(graph: Graph, a: string)
    requires Valid(graph) && (a, a) in ObsoletesSteps(graph.edges)
    ensures IsReported(graph, a)
  {
    StepReaches(ObsoletesSteps(graph.edges), a, a);
    CycleIsReported(graph, a);
  }

  /** Three entries that obsolete each other in a ring are all reported. */
  lemma RingOfThreeIsReported(graph: Graph, a: string, b: string, c: string)
    requires Valid(graph)
    requires (a, b) in ObsoletesSteps(graph.edges)
    requires (b, c) in ObsoletesSteps(graph.edges)
    requires (c, a) in ObsoletesSteps(graph.edges)
    ensures IsReported(graph, a) && IsReported(graph, b) && IsReported(graph, c)
  {
    var steps := ObsoletesSteps(graph.edges);
    StepReaches(steps, a, b);
    StepReaches(steps, b, c);
    StepReaches(steps, c, a);
    ReachesTransitive(steps, a, b, c);
    ReachesTransitive(steps, b, c, a);
    ReachesTransitive(steps, a, c, a);
    ReachesTransitive(steps, b, a, b);
    ReachesTransitive(steps, c, a, c);
    CycleIsReported(graph, a);
    CycleIsReported(graph, b);
    CycleIsReported(graph, c);
  }

  /** Without obsoletes edges there is nothing to report: updates edges form no cycle. */
  lemma UpdatesAreNotReported(graph: Graph)
    requires forall edge | edge in graph.edges :: edge.kind == Updates
    ensures ObsoletesCycles(graph) == []
  {
    if ObsoletesCycles(graph) != [] {
      var cycle := ObsoletesCycles(graph)[0];
      ObsoletesCyclesSpec(graph);
      var slug := cycle.members[0];
      assert IsReported(graph, slug);
      ReportedIffOnCycle(graph, slug);
      var steps := ObsoletesSteps(graph.edges);
      var walk :| WalkBetween(steps, walk, slug, slug);
      assert (walk[0], walk[1]) in steps;
    }
  }

  // --- Theorems about force and cycles ---------------------------------------------------------

  /** The entry [slug] has the derived force [Superseded]. */
  ghost predicate IsSuperseded(graph: Graph, slug: string) {
    ForceOf(graph, slug) == Ok(Superseded)
  }

  /** An entry is superseded exactly when an obsoleted-by step leaves it. */
  lemma SupersededIffStep(graph: Graph, slug: string)
    requires Valid(graph) && HasSlug(graph.entries, slug)
    ensures IsSuperseded(graph, slug) <==> exists next :: (slug, next) in ObsoletedBySteps(graph.edges)
  {
    var entry :| entry in graph.entries && entry.slug == slug;
    assert NamedBy(entry, slug);
    assert FindEntry(graph, slug) == Some(entry);
    if IsSuperseded(graph, slug) {
      var edge :| edge in graph.edges && edge.kind == Obsoletes && edge.target == slug;
      assert (slug, edge.source) in ObsoletedBySteps(graph.edges);
    }
  }

  /** An obsoleted-by step ends at an entry. */
  lemma StepEndsAtEntry(graph: Graph, from: string, to: string)
    requires Valid(graph) && (from, to) in ObsoletedBySteps(graph.edges)
    ensures HasSlug(graph.entries, from) && HasSlug(graph.entries, to)
  {
    var edge :| edge in graph.edges && edge.kind == Obsoletes && (from, to) == (edge.target, edge.source);
    assert IsAuthoredEdge(graph.entries, edge);
  }

  /** Every entry on an obsoletes cycle is superseded, whatever its status says. */
  lemma OnCycleIsSuperseded(graph: Graph, slug: string)
    requires Valid(graph) && OnObsoletesCycle(graph, slug)
    ensures IsSuperseded(graph, slug)
  {
    var steps := ObsoletedBySteps(graph.edges);
    ReachesReversed(graph.edges, slug, slug);
    var walk :| WalkBetween(steps, walk, slug, slug);
    assert (slug, walk[1]) in steps;
    StepEndsAtEntry(graph, slug, walk[1]);
    SupersededIffStep(graph, slug);
  }

  /**
   * From every superseded entry, obsoleted-by steps lead to an entry that is not superseded or to
   * an entry on an obsoletes cycle. Off a cycle, each step leaves fewer entries reachable, and a
   * register is finite, so following the steps ends.
   */
  lemma SupersededReachesEnd(graph: Graph, slug: string) returns (end: string)
    requires Valid(graph) && HasSlug(graph.entries, slug) && IsSuperseded(graph, slug)
    ensures HasSlug(graph.entries, end)
    ensures Reaches(ObsoletedBySteps(graph.edges), slug, end)
    ensures !IsSuperseded(graph, end) || OnObsoletesCycle(graph, end)
    decreases ReachableFrom(ObsoletedBySteps(graph.edges), slug)
  {
    var steps := ObsoletedBySteps(graph.edges);
    SupersededIffStep(graph, slug);
    var next :| (slug, next) in steps;
    StepReaches(steps, slug, next);
    StepEndsAtEntry(graph, slug, next);
    ReachesReversed(graph.edges, next, next);
    if !IsSuperseded(graph, next) || OnObsoletesCycle(graph, next) {
      end := next;
    } else {
      forall s | s in ReachableFrom(steps, next) ensures s in ReachableFrom(steps, slug) {
        ReachableIffReaches(steps, next, s);
        ReachesTransitive(steps, slug, next, s);
        ReachableIffReaches(steps, slug, s);
      }
      ReachableIffReaches(steps, slug, next);
      ReachableIffReaches(steps, next, next);
      assert ReachableFrom(steps, next) < ReachableFrom(steps, slug);
      end := SupersededReachesEnd(graph, next);
      ReachesTransitive(steps, slug, next, end);
    }
  }

  /**
   * The headline: when the check reports no cycle, every superseded entry reaches, by following
   * obsoleted-by steps, an entry that is not superseded.
   */
  lemma SupersededReachesUnsuperseded(graph: Graph, slug: string)
    requires Valid(graph) && ObsoletesCycles(graph) == []
    requires HasSlug(graph.entries, slug) && IsSuperseded(graph, slug)
    ensures exists end :: HasSlug(graph.entries, end)
                          && Reaches(ObsoletedBySteps(graph.edges), slug, end)
                          && !IsSuperseded(graph, end)
  {
    var end := SupersededReachesEnd(graph, slug);
    if OnObsoletesCycle(graph, end) {
      CycleIsReported(graph, end);
    }
  }
}
