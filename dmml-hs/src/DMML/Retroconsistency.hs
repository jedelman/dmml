{-# LANGUAGE OverloadedStrings #-}

-- | Retroconsistency: given a transition's guards, what real facts
-- would need to exist for it to have legitimately already fired — and
-- are they actually there? Jason, 2026-09-02: "if a forest is
-- depleted, there must be someone who depleted it... if these facts
-- aren't in the graph, we should be able to fill them in in a commit
-- as long as it's consistent."
--
-- DMML-first check (this repo's own standing rule,
-- @written-world/CLAUDE.md@'s "DMML first"): this needs NO new grammar
-- or interpreter primitive. A guard's @EXISTS(pattern)@ already says,
-- precisely and structurally, exactly what must be true — retro-
-- consistency is a different ALGORITHM over that same, already-real
-- data ('DMML.Ast.Pattern'\/'PatternHop'\/'PatternTerm'), not new
-- content-authoring surface. Concretely: 'DMML.Guard.evalExists' walks
-- a pattern FORWARD (do real facts satisfy it?) via 'DMML.Guard.stepHop'
-- (private there); this module walks the SAME pattern shape the same
-- direction, but where a hop finds no matching fact, it SYNTHESIZES one
-- instead of failing — the walk itself, not the grammar, is what's new.
--
-- Deliberately scoped to what's actually determinate, not guessed at:
--
--   * A guard whose pattern anchor is unbound (@?var@) is refused, not
--     silently picked for — "some existing node should retroactively
--     gain this fact" has no principled answer without inventing one,
--     and this project has already rejected silently-resolve moves
--     like that once (the old reactive-Contest-minting mechanism,
--     jedelman/dmml#1).
--   * A negated guard that's currently BLOCKED (the forbidden pattern
--     genuinely exists) is refused — minting more facts can only make
--     an EXISTS pattern MORE likely to hold, never retract one, so
--     there is no fact this module could add to fix that; a real
--     modeling problem, not something to paper over.
--   * A multi-hop pattern IS handled (the whole chain gets synthesized,
--     each hop building on the last) — this covers a single machine's
--     own guard chain. Chaining ACROSS separate machines (Jason's
--     quarry example) is handled by 'fixpointRetroconsistency', built
--     2026-09-02 — see that function's own doc comment for the real
--     mechanism and for a correction to what this comment used to claim
--     about it (chasing a FRESHLY-minted node's own governance, which
--     turns out to be structurally impossible — nothing has asserted
--     anything about a brand-new node yet, so there is no governance
--     fact to discover there in the first place).
--
-- Consistency, precisely: at the DATA level, minting is ALWAYS safe by
-- construction here — 'DMML.Materialize.applyCommit' is collision-free
-- (every independent assert just adds an alternative, nothing is ever
-- overwritten), so an implied fact can never structurally conflict with
-- anything already asserted. What this module cannot check is
-- DOMAIN/narrative plausibility (is "npc/whoever" a SENSIBLE actor to
-- have depleted this specific forest) — same boundary this project
-- already draws elsewhere (deterministic code decides WHAT'S missing
-- precisely; an authoring agent decides WHO, using that precise gap as
-- its prompt, never inventing the gap itself).
module DMML.Retroconsistency
  ( ImpliedFact (..)
  , RetroResult (..)
  , retroconsistency
  , retroconsistencyInHistory
  , renderImpliedCommit
  , BrokenGuard (..)
  , GateResult (..)
  , gateConsistentTree
  , ChainStep (..)
  , ChainResult (..)
  , fixpointRetroconsistency
  ) where

import Data.List (foldl', nub)
import qualified Data.Map.Strict as Map
import qualified Data.Set as Set
import Data.Text (Text)
import qualified Data.Text as T

import DMML.Ast
import DMML.Guard (EvalContext (..), evalGuard, lookupTransition)
import DMML.Materialize (IdentifiedCommit (..), WorldSnapshot, applyCommit, applyIdentifiedCommits, currentValue)
import DMML.Surface (parseCommitSurface)
import Text.Megaparsec (errorBundlePretty)

-- | One fact retroconsistency proposes minting to make a guard hold.
-- Always node-valued -- a guard pattern only ever walks node-valued
-- facts to begin with (literal-valued facts never participate in a
-- walk, see 'DMML.Guard''s own doc comment), so nothing this module
-- synthesizes could be a literal either.
data ImpliedFact = ImpliedFact
  { impliedSubject :: Text
  , impliedPredicate :: Text
  , impliedTarget :: Text
  }
  deriving (Eq, Show)

data RetroResult
  = -- | Every guard already holds -- nothing to imply.
    AlreadyConsistent
  | -- | These facts, minted, would make every currently-unsatisfied
    -- guard hold. Order matters when a pattern has more than one hop:
    -- each later fact was synthesized assuming the earlier ones in the
    -- SAME list already exist.
    Implied [ImpliedFact]
  | -- | A guard can't be reconciled by minting anything -- see this
    -- module's own doc comment for the two real cases (unbound anchor,
    -- blocked negation).
    Irreconcilable Text
  deriving (Eq, Show)

resolveTerm :: PatternTerm -> EvalContext -> Maybe Text
resolveTerm TermSelf ctx = Just (ctxSelfNode ctx)
resolveTerm (TermParam name) ctx = Map.lookup name (ctxParams ctx)
resolveTerm (TermVar _) _ = Nothing
resolveTerm (TermNode n) _ = Just n

nodeRefText :: NodeRef -> Text
nodeRefText = T.intercalate "/" . nodeRefSegments

-- | Every node-valued target currently live for one (subject,
-- predicate) pair -- fans out over every live alternative, same as
-- 'DMML.Guard.factsForPredicate' does, since an ungoverned or still-
-- disputed pair is still real, current, matchable fact content.
targetsFor :: Text -> Text -> WorldSnapshot -> [Text]
targetsFor subj pred_ snap =
  [nodeRefText n | (_label, ValueNode n) <- currentValue (subj, pred_) snap]

-- | A deterministic, meaningful fresh node for an unconstrained
-- existential hop -- content-addressed on (subject, predicate) rather
-- than a counter, so two independent retroconsistency runs against the
-- same unresolved pair converge on the SAME proposed node instead of
-- minting two different placeholders for what's really one gap. No
-- hyphens (node ref segments can't contain them, confirmed the hard
-- way earlier this session -- EntropySidecar.hs's own node-naming hit
-- this first).
freshNodeFor :: Text -> Text -> Text
freshNodeFor subj pred_ = "retro/" <> T.map slashToUnderscore subj <> "_" <> pred_
  where
    slashToUnderscore c = if c == '/' then '_' else c

-- | Walks one guard's hop chain from an already-resolved anchor,
-- synthesizing an 'ImpliedFact' for the first hop with no matching real
-- fact and continuing the walk from whatever that hop's (real or
-- freshly-synthesized) target is. Terminates for the same reason
-- 'DMML.Guard.evalExists' does -- a finite hop list, one step per hop.
walkAndImply :: EvalContext -> WorldSnapshot -> Text -> [PatternHop] -> [ImpliedFact]
walkAndImply _ctx _snap _current [] = []
walkAndImply ctx snap current (hop : rest) =
  case [t | t <- targetsFor current (hopPredicate hop) snap, maybe True (== t) boundTarget] of
    (existing : _) -> walkAndImply ctx snap existing rest
    [] ->
      let target = maybe (freshNodeFor current (hopPredicate hop)) id boundTarget
       in ImpliedFact current (hopPredicate hop) target : walkAndImply ctx snap target rest
  where
    boundTarget = resolveTerm (hopTerm hop) ctx

-- | The whole answer for one named transition: walks every AUTHOR-
-- WRITTEN guard (deliberately 'transitionGuards', NOT
-- 'resolveTransition''s own resolved list) -- short-circuiting to
-- 'Irreconcilable' the moment one can't be fixed by minting, otherwise
-- accumulating every implied fact across every currently-unsatisfied
-- guard. 'Nothing' if no such transition is declared -- same "declared
-- vs. not" distinction 'DMML.Guard.mayFire' already draws, for the same
-- reason.
--
-- REAL BUG, found by actually running the forest-depletion example,
-- not by reasoning alone: 'resolveTransition' prepends an IMPLICIT
-- @(self, "state", from)@ guard for a @from -> to@ transition (see its
-- own doc comment) -- this module's first version used that resolved
-- list and, for a forest already asserted @depleted@, dutifully tried
-- to imply the missing @pristine@ state too, since that guard wasn't
-- currently satisfied EITHER. That's backwards, not just noisy: once a
-- machine has moved to its target state, the FROM state must NOT
-- presently hold -- that's what makes it the state being transitioned
-- OUT of, not a real domain precondition retroconsistency could ever
-- legitimately backfill without contradicting the very fact already
-- asserted. The implicit from-state check answers "can this fire
-- RIGHT NOW," a present-tense question this module was never asking;
-- only a transition's own author-written guards (real domain
-- preconditions, like "someone harvested this") are the kind of thing
-- retroconsistency exists to imply.
retroconsistency :: MachineStmt -> Text -> EvalContext -> WorldSnapshot -> Maybe RetroResult
retroconsistency machine ident ctx snap = do
  decl <- lookupTransition machine ident
  let guards = transitionGuards decl
  pure (foldl' step AlreadyConsistent guards)
  where
    step (Irreconcilable msg) _ = Irreconcilable msg
    step acc g
      | evalGuard g ctx snap = acc -- already holds, positive or negated alike -- nothing to imply
      | guardNegated g =
          Irreconcilable
            "negated guard is blocked by a real, currently-asserted fact -- retroconsistency can only add facts, never retract one"
      | otherwise = case resolveTerm (patternAnchor pat) ctx of
          Nothing ->
            Irreconcilable
              "guard's pattern anchor is unbound (?var) -- which existing node should retroactively gain this fact is genuinely underdetermined, not guessed at"
          Just anchorText -> combine acc (Implied (walkAndImply ctx snap anchorText (patternHops pat)))
      where
        pat = existsPattern (guardExists g)
    combine AlreadyConsistent r = r
    combine (Implied xs) (Implied ys) = Implied (xs ++ ys)
    combine (Implied xs) AlreadyConsistent = Implied xs
    combine (Irreconcilable m) _ = Irreconcilable m
    combine _ (Irreconcilable m) = Irreconcilable m

-- | Renders a list of implied facts as a real, parseable DMML Surface
-- commit -- "fill them in in a commit," literally. Declares every
-- predicate it uses (harmless if already declared elsewhere, same
-- idiom 'EntropySidecar.hs''s own @mintAlert@ already uses) since this
-- module has no way to know what the target repo has already declared.
renderImpliedCommit :: Text -> [ImpliedFact] -> Text
renderImpliedCommit verb facts =
  T.unlines $
    ["commit " <> verb]
      ++ ["  declare relation " <> p | p <- nub (map impliedPredicate facts)]
      ++ ["  " <> impliedSubject f <> " `" <> impliedPredicate f <> "` " <> impliedTarget f | f <- facts]

-- Gating a candidate commit on a whole-tree-consistent result -------------
--
-- Jason, 2026-09-02: "let's gate retro commits on a consistent tree."
-- The doc comment above states minting is "ALWAYS safe by construction"
-- at the data level -- true, but incomplete: that only covers the ONE
-- guard a retro commit was generated to satisfy. Adding a fact can
-- still change what OTHER guards, elsewhere in the tree, currently
-- evaluate to -- specifically, it can newly BLOCK a negated guard that
-- held before. A positive guard can never newly FAIL this way (more
-- facts only ever make an @EXISTS@ pattern MORE likely true, never
-- less) -- which was, at the time this gate was built, the only
-- direction that needed checking: nothing here retracted facts yet.
--
-- | Backward inference reads the log, not just the present (Jason,
-- 2026-11-30, choosing this over citing guard evidence at fire time): "A
-- fact can only be consumed once but it can be used multiple times. Many
-- animals can be frightened by a hawk appearing on a perch, but the hawk
-- can only leave its perch once per landing on it."
--
-- Since 2026-11-30 the consistency gate lets a consumption strand other
-- machines' positive guards, so the present is no longer a complete
-- witness of the past: a transition that fired because the hawk was on
-- its perch still fired, even after the hawk has left. 'retroconsistency'
-- alone reads only the snapshot it's handed, and would imply the hawk
-- back onto the perch. This reads the history instead.
--
-- When the transition's guards don't hold now, and its @from -> to@ says
-- it leads to the state the machine is in, find the last commit that set
-- that state and check the world just before it (a fired commit: its
-- guards were evaluated before its own effects, which may consume them)
-- and just after it (an authored commit: the evidence may sit in the same
-- commit). If the guards held at either moment, the transition is
-- explained: @Just (AlreadyConsistent, Just i)@, where @i@ is that
-- commit's index in @history@. Otherwise, or when there's no such moment
-- to read (no @to@ state, the machine isn't in it, no single current
-- state), the answer is the present-snapshot 'retroconsistency' with
-- @Nothing@. A fact consumed before the state was set did not hold when
-- the transition fired, so it is still implied.
--
-- Disclosed edge: the "just after" reading would also accept a fired
-- transition whose own effects assert what its guards required. Neither
-- the commit text nor the snapshot says whether a commit was fired or
-- authored.
retroconsistencyInHistory :: MachineStmt -> Text -> EvalContext -> [IdentifiedCommit] -> Maybe (RetroResult, Maybe Int)
retroconsistencyInHistory machine ident ctx history = do
  decl <- lookupTransition machine ident
  present <- retroconsistency machine ident ctx (applyIdentifiedCommits "world" history)
  let node = nodeRefText (machineNode machine)
      currentState = case currentValue (node, "state") (applyIdentifiedCommits "world" history) of
        [(_, ValueNode n)] -> Just (nodeRefText n)
        _ -> Nothing
      setsState st c =
        or
          [ True
          | ItemFact f <- commitItems (icCommit c)
          , nodeRefText (factSubject f) == node
          , factPredicate f == PredIdent "state"
          , factValue f == ValueNode (NodeRef [st])
          ]
      moment = case (present, transitionTo decl, currentState) of
        (AlreadyConsistent, _, _) -> Nothing
        (_, Just to, Just st) | to == st ->
          case reverse [i | (i, c) <- zip [0 ..] history, setsState st c] of
            [] -> Nothing
            i : _ -> Just i
        _ -> Nothing
      heldAt i =
        any
          (\n -> retroconsistency machine ident ctx (applyIdentifiedCommits "world" (take n history)) == Just AlreadyConsistent)
          [i, i + 1]
  pure $ case moment of
    Just i | heldAt i -> (AlreadyConsistent, Just i)
    _ -> (present, Nothing)

-- GENERALIZED 2026-09-04 (jedelman/dmml#5, chained retract): once a
-- candidate commit can ALSO retract facts (DMML.Fire's chained-retract
-- resolution, same day), the mirror-image risk becomes real too --
-- removing facts can only ever make an @EXISTS@ pattern LESS likely
-- true, never more, so a NEGATED guard can never newly break from
-- retraction (it can only newly become held, the safe direction), and a
-- POSITIVE guard can never newly break from addition (same reasoning as
-- above, the other way around). The two risks are perfectly disjoint by
-- polarity -- so checking every guard, negated or not, for "held
-- before, blocked after" is exactly as complete for a mixed assert+
-- retract candidate as the negated-only check was for an addition-only
-- one, and costs nothing extra for a still addition-only caller: a
-- positive guard genuinely cannot flip to blocked from addition alone,
-- so including it in the scan there finds nothing new (confirmed by
-- rerunning every existing 'gateConsistentTree' caller's own test suite
-- unchanged after dropping the negation filter -- same PASS output).

-- NARROWED 2026-11-30, back to negated guards only. Jason, asked whether
-- the gate should learn that some facts come and go (a season turning
-- strands every guard on the season it ends): "This [is] what consuming a
-- fact is for." A retraction is a consumption: explicit, cited, the commit
-- saying in so many words that something stopped being true. A positive
-- guard elsewhere going false because its fact was consumed is the world
-- changing, not the tree becoming inconsistent -- that transition simply
-- can't fire now, the same as any transition whose guard doesn't hold.
-- What stays a break is the other polarity: an ADDITION that newly
-- satisfies a pattern some negated guard forbids. Found by the Greenstone
-- lore (examples/greenstone-lore), where a literal season guard on a pond
-- made the sky unable to turn to spring; see
-- dev-journal/2026-11-30-consuming-is-not-breaking.md.

-- | One guard, on some OTHER machine\/transition than the one a retro
-- commit was generated for, that held before the candidate facts were
-- applied and is now blocked after.
data BrokenGuard = BrokenGuard
  { brokenMachine :: Text
  , brokenTransition :: Text
  , brokenPredicate :: Text
  }
  deriving (Eq, Show)

data GateResult
  = GateOk
  | GateBroken [BrokenGuard]
  deriving (Eq, Show)

-- | True iff a guard's pattern references a @$param@ anywhere (anchor
-- or any hop). Such a guard can't be generically re-checked here --
-- its real meaning depends on a specific transition FIRING's own
-- argument bindings, which a whole-tree consistency scan doesn't have
-- and structurally can't (it's checking "is the tree still consistent
-- as data," not "would this specific firing still succeed"). Excluded
-- from the scan, not silently treated as passing -- a real, disclosed
-- gap, not a gap in coverage nobody chose.
usesParam :: GuardClause -> Bool
usesParam g = any isParam (patternAnchor pat : map hopTerm (patternHops pat))
  where
    pat = existsPattern (guardExists g)
    isParam (TermParam _) = True
    isParam _ = False

-- | Checks whether applying a candidate commit's own content (facts
-- ADDED, facts RETRACTED, or both) would break any currently-satisfied
-- guard anywhere in the known machine set -- not just the transition
-- the candidate content was generated for. @before@\/@after@ must
-- differ ONLY by the candidate content (the caller's job, same division
-- of responsibility 'DMML.Governance' already has for its own inputs)
-- -- this function doesn't compute the diff itself, it evaluates both
-- snapshots and compares. Checks every non-@$param@ NEGATED guard: an
-- addition that newly satisfies a forbidden pattern. Positive guards a
-- consumption leaves unsatisfied are not breaks (see "NARROWED
-- 2026-11-30" above; from 2026-09-04 to 2026-11-30 they were).
gateConsistentTree :: Map.Map Text MachineStmt -> WorldSnapshot -> WorldSnapshot -> GateResult
gateConsistentTree machines before after =
  case brokens of
    [] -> GateOk
    _ -> GateBroken brokens
  where
    brokens =
      [ BrokenGuard (nodeRefText (machineNode m)) (transitionIdent t) (hopPredicate lastHop)
      | m <- Map.elems machines
      , t <- machineTransitions m
      , g <- transitionGuards t
      , guardNegated g
      , not (usesParam g)
      , let ctx = EvalContext {ctxSelfNode = nodeRefText (machineNode m), ctxParams = Map.empty}
      , evalGuard g ctx before
      , not (evalGuard g ctx after)
      , let lastHop = last (patternHops (existsPattern (guardExists g)))
      ]

-- Cross-machine chaining ---------------------------------------------------
--
-- Jason, 2026-09-02: "cross machine chaining is the way to go next."
-- This module's own earlier doc comment (and the dev-journal entry that
-- first described this follow-up) framed it as "if a freshly-minted
-- node turns out to itself be governed by some machine." That framing
-- doesn't survive contact with how governance actually works here: a
-- BRAND-NEW node (an existential hop's fresh placeholder) has no facts
-- about it at all yet — nothing has asserted anything, so there is no
-- governance edge to discover, full stop. The real chaining case is a
-- BOUND target — a guard hop resolving to a real, ALREADY-EXISTING node
-- (@self \`deliversTo\` warehouse\/central@) — and per this whole
-- project's own convention throughout every real example built this
-- session, a node's governing machine is simply the 'MachineStmt'
-- declared with that same node as its own @machineNode@ — NOT an
-- @equips@\/@trigger@ lookup ('DMML.Governance.findGoverningMachine'),
-- which is reserved for arbitrating a DISPUTED multi-valued pair, a
-- different concern from "does a machine plainly govern this node."

-- | One (machine, transition) link in a fixpoint chain, and the facts
-- it implied.
data ChainStep = ChainStep
  { stepMachine :: Text
  , stepTransition :: Text
  , stepFacts :: [ImpliedFact]
  }
  deriving (Eq, Show)

data ChainResult
  = -- | Every step, in the order they were resolved. The full,
    -- combined fact list (in order, across every step) is
    -- @concatMap stepFacts@ over this.
    ChainOk [ChainStep]
  | -- | The chain broke at this (machine, transition) -- either
    -- retroconsistency itself found it 'Irreconcilable', or applying
    -- its implied facts failed 'gateConsistentTree'. Whatever steps
    -- resolved before this one are NOT returned -- a chain that breaks
    -- partway through is not a partial success; the caller gets
    -- nothing to apply, same all-or-nothing posture
    -- 'sync-spike/broker.sh' already takes for a rejected branch.
    ChainFailed
      { chainFailedAt :: (Text, Text)
      , chainFailedReason :: Text
      }
  deriving (Eq, Show)

-- | Runs retroconsistency to a fixpoint starting from one (machine,
-- transition), gating EVERY step against the full known machine set
-- (not just once at the end -- a later step could just as easily break
-- something an earlier step already relied on holding). When an
-- implied fact's target is a real, existing node that is itself some
-- machine's own declared node, that machine's own transitions are
-- added to the worklist too -- Jason's quarry example: a
-- @deliversTo warehouse\/central@ fact discovered while retro-filling
-- @quarry\/east@'s own @extract@ transition can, in turn, surface
-- @warehouse\/central@'s OWN unsatisfied preconditions (e.g. needing a
-- clerk on record before it can legitimately be receiving deliveries).
--
-- A freshly-minted node (an existential hop's placeholder, never
-- before named anywhere) can never match a declared machine's own
-- node — nothing named it, so nothing governs it yet — and chaining
-- correctly, structurally does nothing further there; see this
-- module's own top-level doc comment for why that's not a workaround,
-- it's the actually-correct conclusion once you check what "governed"
-- can even mean for a node nothing has asserted anything about.
--
-- A newly-reached machine's EVERY declared transition is checked
-- (there's no predicate/context here to pick just one) -- any that
-- come back 'Implied' contribute a further 'ChainStep' and queue their
-- own bound targets in turn; any that are already 'AlreadyConsistent'
-- are silently skipped (nothing new); the first 'Irreconcilable'
-- anywhere fails the whole chain.
--
-- Terminates for a real reason, not an assumption: a visited
-- @(machine, transition)@ set, since a real domain CAN have a cycle
-- (A's transition reaches B, B's reaches back to A).
fixpointRetroconsistency :: Map.Map Text MachineStmt -> Text -> Text -> WorldSnapshot -> ChainResult
fixpointRetroconsistency machines rootMachine rootTransition snap0 =
  go Set.empty [] snap0 [(rootMachine, rootTransition)]
  where
    go _visited stepsAcc _snap [] = ChainOk (reverse stepsAcc)
    go visited stepsAcc snap ((mText, tName) : rest)
      | (mText, tName) `Set.member` visited = go visited stepsAcc snap rest
      | otherwise = case Map.lookup mText machines of
          Nothing -> ChainFailed (mText, tName) "no machine declared with this node -- can't be reached, only reported here as a defensive check"
          Just m ->
            let ctx = EvalContext {ctxSelfNode = mText, ctxParams = Map.empty}
                visited' = Set.insert (mText, tName) visited
             in case retroconsistency m tName ctx snap of
                  Nothing -> ChainFailed (mText, tName) "no such transition declared on this machine"
                  Just (Irreconcilable msg) -> ChainFailed (mText, tName) msg
                  Just AlreadyConsistent -> go visited' stepsAcc snap rest
                  Just (Implied facts) ->
                    case applyFacts snap facts of
                      Left err -> ChainFailed (mText, tName) ("internal: rendered implied commit did not parse -- " <> err)
                      Right snap' -> case gateConsistentTree machines snap snap' of
                        GateBroken broken ->
                          ChainFailed
                            (mText, tName)
                            ( "would break: "
                                <> T.intercalate
                                  "; "
                                  [brokenMachine b <> "'s " <> brokenTransition b <> " (" <> brokenPredicate b <> ")" | b <- broken]
                            )
                        GateOk ->
                          let newTargets =
                                [ (impliedTarget f, transitionIdent t2)
                                | f <- facts
                                , Just m2 <- [Map.lookup (impliedTarget f) machines]
                                , t2 <- machineTransitions m2
                                ]
                           in go visited' (ChainStep mText tName facts : stepsAcc) snap' (rest ++ newTargets)

    -- Applies a step's implied facts the same real way a caller would
    -- -- through 'renderImpliedCommit' and a real parse, not by
    -- constructing 'FactStmt' values directly -- so every step of a
    -- chain is provably real, parseable DMML the whole way through, the
    -- same discipline this session held to everywhere else content got
    -- minted. Should never actually fail (renderImpliedCommit's own
    -- output has been real, valid Surface syntax in every case tested
    -- so far) -- handled as a real, reported failure rather than
    -- 'error', not because it's expected, but because a total function
    -- doesn't get to assume its own dependencies never regress.
    applyFacts snap facts = case parseCommitSurface (renderImpliedCommit "chains" facts) of
      Left e -> Left (T.pack (errorBundlePretty e))
      Right c -> Right (applyCommit "retro" snap c)
