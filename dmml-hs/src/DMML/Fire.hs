{-# LANGUAGE OverloadedStrings #-}

-- | Phase 3 of the 2026-09-03 authoring-tools plan (Phase 2 generalized
-- 'Effect'; this module is the "machines govern all transitions" half
-- Jason called for in the same breath: "build phase 2/3 -- they're the
-- same"). Real execution semantics for a machine transition, finally --
-- until this module, NOTHING in @dmml-hs@ ever applied an 'Effect'
-- (confirmed by reading 'DMML.Guard'\'s own doc comment before writing
-- any of this: @mayFire@ answers "is this legal," it never acts).
--
-- Deliberately does NOT mutate a 'DMML.Materialize.WorldSnapshot' in
-- place. Per the "DMML is the evidence, not any tool's or agent's
-- say-so" principle (Paper 2 §10; also why 'DMML.Retroconsistency'
-- renders a real, re-parseable commit instead of poking the snapshot
-- directly), firing a transition resolves its effects to concrete facts
-- and renders them as ordinary DMML Surface commit text -- the exact
-- same real @validate-commit@\/@check-declared@\/@retro-gate@ pipeline
-- any other commit goes through is what actually applies it. This module
-- only gets you from "a transition legally fired" to "here is the commit
-- that firing produced," nothing more.
--
-- UPDATED 2026-09-04 (jedelman/dmml#4): 'EffectRetract' firing used to
-- refuse outright -- DMML's real commit grammar only retracts a fact via
-- a @consumes@ block naming the specific prior commit (@uri#cid@) that
-- asserted it, and a 'DMML.Materialize.WorldSnapshot' built the ordinary
-- way ('DMML.Materialize.applyCommit') never carries one. The fix isn't
-- in this module -- it's that a caller can now build a snapshot WITH
-- real provenance ('DMML.Materialize.applyIdentifiedCommit'), and once
-- it does, this module builds a real @consumes@ citation from whatever
-- 'DMML.Materialize.currentValueWithProvenance' reports. A retract still
-- refuses, honestly, when the snapshot in hand has no real provenance to
-- cite -- see 'FireRetractNoProvenance'.
--
-- UPDATED AGAIN 2026-09-04 (jedelman/dmml#5): a retract can now be
-- CHAINED, mirroring a guard's own multi-hop 'DMML.Ast.Pattern' -- real
-- output a free model wrote unprompted (dev-journal/2026-09-04-complex-
-- machine-eval.md's @trial-02.dmml@). Every hop the chain walks gets
-- independently resolved and independently cited (see
-- 'resolveRetractHops') -- each is its own real fact, each needs its
-- own real provenance and its own ambiguity check, same discipline as
-- the single-hop case just applied per-hop. And because firing can now
-- remove several facts at once (not just add them), 'fireTransition'
-- gates every firing against 'DMML.Retroconsistency.gateConsistentTree'
-- (generalized the same day to check both guard polarities) -- Jason's
-- own framing, walked through directly: "what if a chained retract
-- leaves it in an invalid state? I guess the transition is invalid."
-- That's exactly the refusal 'FireWouldBreakConsistency' is for.
--
-- NARROWED 2026-11-30: a consumption that leaves some other positive
-- guard unsatisfied is no longer refused (Jason: "This [is] what
-- consuming a fact is for"). The gate now refuses only an addition that
-- breaks a negated guard -- see 'DMML.Retroconsistency'.
module DMML.Fire
  ( ResolvedFact (..)
  , ResolvedEffect (..)
  , FireError (..)
  , fireTransition
  , fireTransitionFromFacts
  , renderFiredCommit
  , renderFiredCommits
  , renderFiredMachine
  ) where

import Control.Monad (when)
import Data.Char (isAsciiLower, isAsciiUpper, isDigit, toUpper)
import Data.List (nub, sort, sortOn)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as T

import DMML.Ast
import DMML.MachineFacts (DecodeError, decodeDormantFromSnapshot, decodeMachineFromSnapshot, encodeDormant, encodeMachine)
import DMML.Guard (EvalContext (..), mayFire, resolveTerm)
import DMML.Materialize (WorldSnapshot (..), applyCommit, currentValueWithProvenance)
import DMML.Retroconsistency (BrokenGuard (..), GateResult (..), gateConsistentTree)
import DMML.Surface (parseCommitSurface)

-- | One concrete fact a fired transition's assert effect resolved to.
data ResolvedFact = ResolvedFact
  { rfSubject :: Text
  , rfPredicate :: PredicateRef
  , rfValue :: Value
  }
  deriving (Eq, Show)

-- | One fired transition's effect, resolved: either a concrete fact to
-- assert, or a real, cited retraction. A single chained 'EffectRetract'
-- resolves to MULTIPLE 'ResolvedRetract's -- one per hop it walked, each
-- independently cited -- so this stays a flat list at the
-- 'fireTransition' level rather than mirroring 'Effect'\'s own 1:1
-- shape; 'renderFiredCommit' still renders every entry from one source
-- effect adjacently, in the order they were resolved (which is the
-- order the transition declared its hops in).
data ResolvedEffect
  = ResolvedAssert ResolvedFact
  | -- | @(subject, predicate, an optional resolved value, the real
    -- StrongRef being cited)@ -- the one live alternative this retract's
    -- citation actually consumes. The value, when the author's effect
    -- had one, renders into the produced @consumes@\/@fact@ entry's own
    -- pre-existing optional object position ('DMML.Ast.factConsumeObject')
    -- and is genuinely load-bearing as of 2026-09-04: 'DMML.Materialize'\'s
    -- @applyConsume@ now removes only the alternative matching this
    -- value, not the whole key -- see 'DMML.Ast.Effect'\'s own doc
    -- comment.
    ResolvedRetract Text PredicateRef (Maybe Value) StrongRef
  | -- | An 'EffectSpawn' resolved: a genuinely new 'MachineStmt',
    -- identical to its template's states\/transitions, with
    -- 'machineNode' set to the concrete node the firing bound. Does
    -- NOT go through 'gateCheck' or 'renderFiredCommit' -- a spawned
    -- machine asserts and retracts no facts itself, so it has nothing
    -- for the fact-consistency gate to check yet (its OWN guards only
    -- start mattering once something tries to fire one of ITS
    -- transitions, the same as any other authored machine). Rendered
    -- separately, via 'renderFiredMachine'.
    --
    -- Real, disclosed caveat for any caller: this module has no view
    -- of every machine that has EVER been spawned, only the @machines@
    -- map a caller passed into this one 'fireTransition' call -- if a
    -- caller doesn't register a spawned machine (by writing
    -- 'renderFiredMachine'\'s output to a file and adding it to a
    -- future @machines@ map, e.g. via @--machine@ the way
    -- @app/FireTransition.hs@ already does for hand-authored ones), it
    -- silently stops existing for firing purposes, even though the
    -- fact-level world snapshot has no way to notice a machine went
    -- missing (nothing about a spawn asserts a fact). Likewise, two
    -- spawns (or a spawn and a hand-authored machine) resolving to the
    -- SAME node collide the instant a caller merges them into one
    -- @machines@ map -- this module doesn't know the full corpus of
    -- every machine ever spawned, so it can't detect that collision
    -- itself; always spawn onto a freshly-minted node, never a reused
    -- one.
    ResolvedSpawn MachineStmt
  | -- | A graft's dormant genes: the states and transitions it carried that
    -- didn't take, held on the child's node (see
    -- 'DMML.MachineFacts.encodeDormant'). Like a spawn, it asserts no
    -- ordinary fact for the gate; it renders as the same one-fact commits.
    ResolvedDormant MachineStmt
  deriving (Eq, Show)

data FireError
  = -- | No such transition declared on this machine.
    FireNotDeclared
  | -- | The transition is declared, but its guards don't currently hold.
    FireBlocked
  | -- | An effect's subject term (or, for a chained retract, an
    -- intermediate hop's own term) didn't resolve to a concrete node --
    -- a @?var@ (never binds, per 'resolveTerm'\'s own doc comment) or an
    -- unbound @$param@ 'EvalContext' has no binding for. Nothing an
    -- effect targets is ever existentially open in a real firing:
    -- whatever fires must know exactly what it's acting on, at every
    -- step of a chain, not just the first.
    FireUnresolvedSubject Effect
  | -- | Same as above, for an 'EffectValueTerm' asserted (or retract's
    -- terminal) value.
    FireUnresolvedValue Effect
  | -- | A retract effect's (subject, predicate) has no live fact at all
    -- in the snapshot -- nothing to retract. For a chained retract, this
    -- can fire on any hop along the walk, not just the terminal one --
    -- the whole chain fails closed together (see 'resolveRetractHops'),
    -- never partially.
    FireRetractNoSuchFact Effect
  | -- | A retract effect's (subject, predicate) has a live fact, but it
    -- was materialized the ordinary, provenance-free way
    -- ('DMML.Materialize.applyCommit') rather than with a real
    -- 'DMML.Ast.StrongRef' ('DMML.Materialize.applyIdentifiedCommit') --
    -- there is genuinely no real @uri#cid@ to cite, so this refuses
    -- rather than fabricate one. Real, disclosed fix: materialize the
    -- world snapshot passed to 'fireTransition' with real identified
    -- commits (see @app/FireTransition.hs@'s use of
    -- 'DMML.LocalIdentity.localFileRef').
    FireRetractNoProvenance Effect
  | -- | A retract effect's (subject, predicate) currently has MORE THAN
    -- ONE live alternative -- at ANY step of a chain, not just the
    -- terminal one. 'DMML.Materialize'\'s own @consumes@ application
    -- (@applyConsume@) deletes every live alternative for a (subject,
    -- predicate) key unconditionally, regardless of which @uri#cid@ the
    -- @consumes@ entry actually names -- so citing just ONE of several
    -- live alternatives' provenance while the applied commit would
    -- silently delete ALL of them (including ones this retract never
    -- cited) would misrepresent what's actually being consumed. Refuses
    -- rather than pick one alternative's citation to stand in for a
    -- broader deletion nobody actually authorized.
    FireRetractAmbiguous Effect
  | -- | An 'EffectSpawn'\'s template 'NodeRef' doesn't name any machine
    -- in the known @machines@ map this 'fireTransition' call was given
    -- -- there is nothing to copy states\/transitions from. Unlike a
    -- retract's provenance refusals, this is never a "materialize it
    -- differently" fix: the caller must include the template machine
    -- in @machines@ (the same @--machine@ gating @app/FireTransition.hs@
    -- already uses for cross-machine guard checks covers this too).
    FireSpawnTemplateNotFound Effect NodeRef
  | -- | 'fireTransitionFromFacts' only: the acting machine's OWN
    -- structure couldn't be decoded from the snapshot's live facts --
    -- see 'DMML.MachineFacts.DecodeError'. Never produced by ordinary
    -- 'fireTransition' (which takes an already-parsed 'MachineStmt'
    -- directly, nothing to decode).
    FireMachineDecodeError DecodeError
  | -- | An 'EffectGraft'\'s parent names no machine: neither one in the
    -- known @machines@ map nor one that lives as facts in the snapshot.
    FireGraftParentNotFound Effect Text
  | -- | The graft pool (@pool/graft `next` N@) holds something other than
    -- a whole number, so no child name can be drawn from it. A missing or
    -- ambiguous pool is refused the way any retract is
    -- ('FireRetractNoSuchFact', 'FireRetractAmbiguous').
    FireGraftPoolInvalid Effect
  | -- | The child's name, drawn from the pool, already names a live
    -- subject or a known machine. Refused, never reused: the name is how a
    -- graft is guaranteed unique.
    FireGraftNameTaken Effect Text
  | -- | A transition with more than one graft. Each graft draws once from
    -- the pool, and a firing reads the pool once, so two would draw the
    -- same number.
    FireGraftMoreThanOne
  | -- | Firing legally, and resolving every effect soundly, would still
    -- leave the world in a state where some OTHER guard -- on this
    -- machine or any other in the known set -- that held before this
    -- firing is newly blocked after it. Jason's own framing, verbatim:
    -- "what if a chained retract leaves it in the invalid state? I
    -- guess the transition is invalid." This is that refusal. Carries
    -- every broken guard found (see
    -- 'DMML.Retroconsistency.gateConsistentTree'), not just the first,
    -- so a caller can report the whole real picture. A real, disclosed
    -- limitation shared with 'DMML.Retroconsistency'\'s own gate: a
    -- guard that itself depends on a @$param@ can't be generically
    -- re-checked here (its real meaning depends on a specific OTHER
    -- firing's own argument bindings, which this snapshot-level check
    -- doesn't have) and is excluded from the scan, not silently passed.
    FireWouldBreakConsistency [BrokenGuard]
  deriving (Eq, Show)

-- | Fires one named transition: checks it's declared and legal (via
-- 'mayFire', unchanged), resolves every effect under @ctx@'s bindings
-- against @snap@ (fails closed on the first effect, or hop, that can't
-- be soundly resolved), then gates the WHOLE resolved set against every
-- guard in @machines@ (the full known machine set, including the firing
-- one) before returning success -- never emits a partial or
-- consistency-breaking result. @machines@ is the caller's
-- responsibility to assemble as the real, currently-relevant machine
-- set (same division of responsibility 'DMML.Retroconsistency.
-- gateConsistentTree' already has for its own callers) -- passing just
-- the firing machine alone is legal (it still checks that machine's OWN
-- other transitions), just narrower coverage than including the rest of
-- a real world's machines.
fireTransition :: Map.Map Text MachineStmt -> MachineStmt -> Text -> EvalContext -> WorldSnapshot -> Either FireError [ResolvedEffect]
fireTransition machines machine ident ctx snap =
  case mayFire machine ident ctx snap of
    Nothing -> Left FireNotDeclared
    Just (False, _, _) -> Left FireBlocked
    Just (True, rawEffects, _to) -> do
      when (length [() | EffectGraft {} <- rawEffects] > 1) (Left FireGraftMoreThanOne)
      effects <- concat <$> traverse (resolveOneEffect machines ctx snap) rawEffects
      -- A 'ResolvedSpawn' asserts no fact, so it has nothing for the
      -- fact-consistency gate to check -- only the fact-shaped effects
      -- go through 'gateCheck'\/'renderFiredCommit'; see 'ResolvedSpawn's
      -- own doc comment for why a spawned machine's OWN guards are a
      -- separate, later concern.
      let factEffects = [e | e <- effects, isFactEffect e]
      gateCheck machines snap factEffects
      pure effects
  where
    isFactEffect ResolvedSpawn {} = False
    isFactEffect ResolvedDormant {} = False
    isFactEffect _ = True

-- | Phase 2 of "machines and facts, unified": fires a transition on a
-- machine whose OWN existence and structure come entirely from live
-- facts in @snap@ -- decoded via 'DMML.MachineFacts.decodeMachineFromSnapshot',
-- then handed to the ordinary, UNCHANGED 'fireTransition' above. A
-- machine sourced this way is fired exactly as if it had been parsed
-- from hand-authored Surface text; nothing about the rest of this
-- module treats it differently once decoded.
--
-- @machines@ is still the caller's responsibility to assemble (same
-- division of labor 'fireTransition' already has) -- this only decodes
-- the ONE machine actually firing, not every machine 'gateCheck' or a
-- spawn's template lookup might need; a caller wanting the rest of a
-- fact-sourced world's machines in scope has to decode each of those
-- the same way and add them to @machines@ itself.
fireTransitionFromFacts :: Map.Map Text MachineStmt -> NodeRef -> Text -> EvalContext -> WorldSnapshot -> Either FireError [ResolvedEffect]
fireTransitionFromFacts machines machineNodeRef ident ctx snap =
  case decodeMachineFromSnapshot machineNodeRef snap of
    Left err -> Left (FireMachineDecodeError err)
    Right machine -> fireTransition machines machine ident ctx snap

-- | Renders the resolved effects as a real commit, re-parses it, and
-- applies it to @before@ to get @after@ -- gating against the ACTUAL
-- commit firing would produce (dogfooding the real render+parse path,
-- not a shadow representation) rather than a hand-rolled diff. An empty
-- effects list (a transition with only a guard\/from-to pair, no real
-- effects at all) can't render to a parseable commit (DMML rejects an
-- empty commit) -- correctly treated as nothing to gate, since no
-- change at all can't break anything either.
gateCheck :: Map.Map Text MachineStmt -> WorldSnapshot -> [ResolvedEffect] -> Either FireError ()
gateCheck machines before effects = case parseCommitSurface (renderFiredCommit "gate_check" effects) of
  Left _ -> Right ()
  Right stmt ->
    let after = applyCommit "gate_check" before stmt
     in case gateConsistentTree machines before after of
          GateOk -> Right ()
          GateBroken broken -> Left (FireWouldBreakConsistency broken)

resolveTermOrFail :: Effect -> EvalContext -> PatternTerm -> Either FireError Text
resolveTermOrFail eff ctx t = maybe (Left (FireUnresolvedSubject eff)) Right (resolveTerm t ctx)

resolveEffectValueToNode :: Effect -> EvalContext -> EffectValue -> Either FireError Value
resolveEffectValueToNode eff ctx val = case val of
  EffectValueTerm t ->
    maybe (Left (FireUnresolvedValue eff)) (Right . ValueNode . NodeRef . T.splitOn "/") (resolveTerm t ctx)
  EffectValueLiteral lit -> Right (ValueLiteral lit)

-- | The one real lookup every retraction (a chain's own intermediate
-- hop or its terminal predicate alike) goes through: with a value to
-- match, exactly one LIVE ALTERNATIVE WHOSE VALUE EQUALS IT, with real
-- provenance, or refuse -- other live alternatives for the same key are
-- no longer even a consideration, since 'DMML.Materialize.applyConsume'
-- (updated the same day) now actually deletes only the one being cited,
-- not the whole key. Without a value (the old bare @retract <ident>@
-- sugar, or a general retract that never named one), falls back to the
-- pre-existing wildcard discipline: exactly one live alternative
-- overall, or refuse as ambiguous -- a value-less retract with several
-- live alternatives has no principled way to pick just one, and
-- wildcard-deleting all of them without the author ever citing more
-- than one would misrepresent what was actually authorized. Shared so a
-- chain's per-hop checks and the pre-existing single-hop case are
-- provably the same discipline, not two similar-looking copies.
resolveSingleRetract :: Effect -> WorldSnapshot -> Text -> PredicateRef -> Maybe Value -> Either FireError ResolvedEffect
resolveSingleRetract eff snap subjText predRef mVal =
  case currentValueWithProvenance (subjText, predText predRef) snap of
    [] -> Left (FireRetractNoSuchFact eff)
    alts -> case mVal of
      Nothing -> case alts of
        [(_label, Just ref, _v)] -> Right (ResolvedRetract subjText predRef mVal ref)
        [(_label, Nothing, _v)] -> Left (FireRetractNoProvenance eff)
        _ -> Left (FireRetractAmbiguous eff)
      Just v -> case [(label, ref) | (label, ref, v') <- alts, v' == v] of
        [] -> Left (FireRetractNoSuchFact eff)
        [(_label, Just ref)] -> Right (ResolvedRetract subjText predRef mVal ref)
        [(_label, Nothing)] -> Left (FireRetractNoProvenance eff)
        _ -> Left (FireRetractAmbiguous eff)

-- | Walks a chained retract's intermediate hops from @anchor@,
-- resolving each hop's own term to a concrete node (never fans out --
-- an intermediate hop's term must resolve via 'resolveTerm' alone, the
-- same way a guard's bound hop would, since there is no principled
-- "any of several" answer for what to actually delete), retracting the
-- walked edge at each step -- CITING the resolved target as the value
-- to match (not a wildcard), so a hop whose (subject, predicate) has
-- OTHER live alternatives besides the one actually walked only removes
-- the walked one, leaving the rest intact. Returns the FINAL anchor the
-- transition's terminal predicate\/value applies to. An empty hop list
-- (the ordinary, pre-existing single-hop case) is a no-op: @(anchor,
-- [])@.
resolveRetractHops :: Effect -> EvalContext -> WorldSnapshot -> Text -> [PatternHop] -> Either FireError (Text, [ResolvedEffect])
resolveRetractHops _ _ _ anchor [] = Right (anchor, [])
resolveRetractHops eff ctx snap anchor (hop : rest) = do
  targetText <- resolveTermOrFail eff ctx (hopTerm hop)
  let targetValue = ValueNode (NodeRef (T.splitOn "/" targetText))
  retracted <- resolveSingleRetract eff snap anchor (PredIdent (hopPredicate hop)) (Just targetValue)
  (finalAnchor, more) <- resolveRetractHops eff ctx snap targetText rest
  pure (finalAnchor, retracted : more)

-- | Takes the known @machines@ map (needed by 'EffectSpawn', to look up
-- its template, and by 'EffectGraft', to find a parent) alongside the context every effect kind
-- already needed -- threaded through from 'fireTransition'\'s own
-- first argument, not looked up some other way.
resolveOneEffect :: Map.Map Text MachineStmt -> EvalContext -> WorldSnapshot -> Effect -> Either FireError [ResolvedEffect]
resolveOneEffect _machines ctx _snap eff@(EffectAssert subjTerm predRef val) = do
  subjText <- resolveTermOrFail eff ctx subjTerm
  value <- resolveEffectValueToNode eff ctx val
  pure [ResolvedAssert ResolvedFact {rfSubject = subjText, rfPredicate = predRef, rfValue = value}]
resolveOneEffect _machines ctx snap eff@(EffectRetract subjTerm hops finalPred finalMVal) = do
  subjText <- resolveTermOrFail eff ctx subjTerm
  (finalAnchor, hopRetracts) <- resolveRetractHops eff ctx snap subjText hops
  finalValResolved <- traverse (resolveEffectValueToNode eff ctx) finalMVal
  finalRetract <- resolveSingleRetract eff snap finalAnchor finalPred finalValResolved
  pure (hopRetracts ++ [finalRetract])
resolveOneEffect machines ctx _snap eff@(EffectSpawn newNodeTerm templateRef) = do
  newNodeText <- resolveTermOrFail eff ctx newNodeTerm
  let templateText = T.intercalate "/" (nodeRefSegments templateRef)
  template <- maybe (Left (FireSpawnTemplateNotFound eff templateRef)) Right (Map.lookup templateText machines)
  let spawned = template {machineNode = NodeRef (T.splitOn "/" newNodeText)}
  pure [ResolvedSpawn spawned]
resolveOneEffect machines ctx snap eff@(EffectGraft rootTerm scionTerm) = do
  rootText <- resolveTermOrFail eff ctx rootTerm
  scionText <- resolveTermOrFail eff ctx scionTerm
  rootstock <- graftParent rootText
  scion <- graftParent scionText
  poolRetract <- resolveSingleRetract eff snap graftPool (PredIdent "next") Nothing
  n <- case currentValueWithProvenance (graftPool, "next") snap of
    [(_, _, ValueLiteral (LitNumber t))] | not (T.null t), T.all isDigit t -> Right (read (T.unpack t) :: Integer)
    _ -> Left (FireGraftPoolInvalid eff)
  let scionWord = graftWord snap scionText
      childText = graftWord snap rootText <> upperFirst scionWord <> "/" <> T.pack (show n)
      live k = not (null (currentValueWithProvenance k snap))
      taken = Map.member childText machines || any (\k@(subj, _) -> subj == childText && live k) (Map.keys (snapshotFacts snap))
  when taken (Left (FireGraftNameTaken eff childText))
  let node t = ValueNode (NodeRef (T.splitOn "/" t))
      assertF subj p v = ResolvedAssert ResolvedFact {rfSubject = subj, rfPredicate = PredIdent p, rfValue = v}
      seed = case currentValueWithProvenance (rootText, "state") snap of
        [(_, _, v)] -> [assertF childText "state" v]
        _ -> []
      childNode = NodeRef (T.splitOn "/" childText)
      dormantOf t = decodeDormantFromSnapshot (NodeRef (T.splitOn "/" t)) snap
      (child, dormant) = graftUnion childNode scionWord n (rootstock, dormantOf rootText) (scion, dormantOf scionText)
  pure $
    [ poolRetract
    , assertF graftPool "next" (ValueLiteral (LitNumber (T.pack (show (n + 1)))))
    , assertF childText "rootstock" (node rootText)
    , assertF childText "scion" (node scionText)
    ]
      ++ seed
      ++ [ResolvedSpawn child]
      ++ [ResolvedDormant dormant | not (null (machineStates dormant) && null (machineTransitions dormant))]
  where
    graftParent t = case Map.lookup t machines of
      Just m -> Right m
      Nothing -> either (const (Left (FireGraftParentNotFound eff t))) Right (decodeMachineFromSnapshot (NodeRef (T.splitOn "/" t)) snap)

-- | The shared pool every graft draws its number from: @pool/graft `next`
-- N@, a whole number. A graft consumes it and asserts N+1 -- the only
-- arithmetic in DMML's effects (2026-12-01, Jason: grafted machines
-- "named by their lineage, pulling tokens from a shared pool, in a way
-- that's guaranteed to be unique. Numbers are ok."). Uniqueness rests on
-- DMML's own rule that a fact is consumed once.
graftPool :: Text
graftPool = "pool/graft"

-- | A parent's word in its child's name. A grafted parent (one with a
-- @rootstock@ fact) is known by its first segment, its own lineage word; any
-- other by its last segment, joined to earlier ones until it starts with a
-- letter (@acorn/1@ is @acorn1@). Only letters, digits and @_@ survive.
graftWord :: WorldSnapshot -> Text -> Text
graftWord snap t = clean raw
  where
    segs = T.splitOn "/" t
    grafted = not (null (currentValueWithProvenance (t, "rootstock") snap))
    raw = if grafted then T.takeWhile (/= '/') t else back (init segs) (last segs)
    back rest w
      | startsLetter w || null rest = w
      | otherwise = back (init rest) (last rest <> upperFirst w)
    clean w =
      let w' = T.filter (\c -> letter c || isDigit c || c == '_') w
       in if startsLetter w' then w' else "g" <> w'
    letter c = isAsciiLower c || isAsciiUpper c
    startsLetter w = maybe False (letter . fst) (T.uncons w)

upperFirst :: Text -> Text
upperFirst w = maybe w (\(c, r) -> T.cons (toUpper c) r) (T.uncons w)

-- | Graft as union (Jason, 2026-12-01: "A hawk can't sneak and a fox can't
-- fly, but a hawk-fox can sneak and fly"), with straight dormancy (same day:
-- "Let's take straight dormancy, no need for chance. Lets us do
-- prophecies"). Returns the child's live machine and its dormant genes.
--
-- * The rootstock gives the life: its live states and transitions always
--   take, and the child starts in its state.
-- * Everything else is a candidate: the rootstock's dormant genes, then the
--   scion's live and dormant ones. A scion transition named like one of the
--   rootstock's (live or dormant) is dropped when it's the same move (equal
--   machine facts), and otherwise renamed by lineage: the name plus the
--   scion's word, plus the pool number until it's free. Scion transitions
--   are taken in name order, so nothing depends on how a parent was stored.
-- * A candidate takes when the child can reach it: it has no @from@, or its
--   @from@ is a state the rootstock has or a taken transition leads to,
--   repeated until nothing new takes. Same-named states are one state, which
--   is how two parents' moves reach each other. What never connects stays
--   dormant, carried on the child for a later graft to wake. Nothing is
--   random, so what will wake, and what would wake it, can be foretold.
graftUnion :: NodeRef -> Text -> Integer -> (MachineStmt, ([StateDecl], [TransitionDecl])) -> (MachineStmt, ([StateDecl], [TransitionDecl])) -> (MachineStmt, MachineStmt)
graftUnion child scionWord n (r, (rDormStates, rDormTs)) (s, (sDormStates, sDormTs)) =
  ( MachineStmt child (rootStates ++ uniqStates [st | st <- candStates, stateIdent st `elem` reach]) (machineTransitions r ++ taken) (machineSpan r)
  , MachineStmt child (uniqStates [st | st <- candStates, stateIdent st `notElem` reach]) dormant (machineSpan r)
  )
  where
    rootStates = machineStates r
    rootNames = map stateIdent rootStates
    rootTs = machineTransitions r ++ rDormTs
    candStates = [st | st <- rDormStates ++ machineStates s ++ sDormStates, stateIdent st `notElem` rootNames]
    uniqStates = foldl (\acc st -> if stateIdent st `elem` map stateIdent acc then acc else acc ++ [st]) []
    scionTs = go (map transitionIdent (rootTs ++ machineTransitions s ++ sDormTs)) (sortOn transitionIdent (machineTransitions s ++ sDormTs))
    (reach, taken, dormant) = grow rootNames [] (rDormTs ++ scionTs)
    grow cl got rest =
      let ok t = maybe True (`elem` cl) (transitionFrom t)
          now = filter ok rest
       in if null now
            then (cl, got, rest)
            else grow (cl ++ [to | t <- now, Just to <- [transitionTo t], to `notElem` cl]) (got ++ now) (filter (not . ok) rest)
    go _ [] = []
    go names (t : ts) = case [x | x <- rootTs, transitionIdent x == transitionIdent t] of
      [] -> t : go names ts
      (twin : _)
        | sameMove twin t -> go names ts
        | otherwise ->
            let i = fresh names (transitionIdent t <> upperFirst scionWord)
             in t {transitionIdent = i} : go (i : names) ts
    fresh names c = if c `elem` names then fresh names (c <> T.pack (show n)) else c
    sameMove a b = canon a == canon b
    canon t = sort (map show (encodeMachine (MachineStmt (NodeRef ["x"]) [] [t {transitionIdent = "x"}] (Span "x"))))

predText :: PredicateRef -> Text
predText RdfType = "a"
predText (PredIdent t) = t

renderValue :: Value -> Text
renderValue (ValueNode n) = T.intercalate "/" (nodeRefSegments n)
renderValue (ValueLiteral (LitString s)) = "\"" <> T.concatMap esc s <> "\""
  where
    esc '"' = "\\\""
    esc '\\' = "\\\\"
    esc c = T.singleton c
renderValue (ValueLiteral (LitNumber n)) = n
renderValue (ValueLiteral (LitBoolean b)) = if b then "true" else "false"

-- | Renders resolved effects as a real, parseable DMML Surface commit --
-- asserts follow the same idiom as
-- 'DMML.Retroconsistency.renderImpliedCommit' (declares every plain-ident
-- predicate it uses, harmless if already declared elsewhere; an
-- 'RdfType' predicate uses the @::@ sugar and needs no @declare@ line);
-- every retract (each hop of a chain included) becomes its own @fact@
-- entry inside a single trailing @consumes@ block, citing the real
-- 'StrongRef' 'fireTransition' already resolved it against -- never a
-- fabricated one. Facts and retracts render in the order they were
-- resolved, which for a chain is hop order.
renderFiredCommit :: Text -> [ResolvedEffect] -> Text
renderFiredCommit verb effects =
  T.unlines $
    ["commit " <> verb]
      ++ ["  declare relation " <> p | p <- nub [predText (rfPredicate f) | ResolvedAssert f <- effects, rfPredicate f /= RdfType]]
      ++ [factLine f | ResolvedAssert f <- effects]
      ++ consumesBlock
  where
    factLine f = case rfPredicate f of
      RdfType -> "  " <> rfSubject f <> " :: a " <> renderValue (rfValue f)
      PredIdent p -> "  " <> rfSubject f <> " `" <> p <> "` " <> renderValue (rfValue f)

    retracts = [(subj, predRef, mVal, ref) | ResolvedRetract subj predRef mVal ref <- effects]
    consumesBlock
      | null retracts = []
      | otherwise =
          ["  consumes"]
            ++ concat
              [ [ "    fact " <> strongRefUri ref <> "#" <> strongRefCid ref
                , "      " <> subj <> " . " <> predText predRef <> maybe "" ((" = " <>) . renderValue) mVal
                ]
              | (subj, predRef, mVal, ref) <- retracts
              ]

-- | Phase 3 of "machines and facts, unified" (dev-journal/2026-09-17):
-- the OTHER way a 'ResolvedSpawn' can become real, applied content --
-- as facts, straight into the same fact universe everything else
-- lives in, never touching 'DMML.Surface'\'s parser at all. Where
-- 'renderFiredMachine' below renders ONE spawned machine as a Surface
-- @machine@ block (needs re-parsing before it's fireable again, and
-- invisible to 'DMML.MachineFacts'-based candidate enumeration until
-- it is), this renders EVERY resolved effect -- ordinary facts AND
-- every spawned machine's own structure alike -- as real DMML Surface
-- COMMITS, so a spawned machine is immediately fact-native: fireable
-- via 'DMML.Fire.fireTransitionFromFacts' the instant these commits
-- are applied, no round-trip.
--
-- Returns MULTIPLE commits, not one, because of the one hard
-- constraint this whole design fits inside (confirmed by actually
-- parsing real content, @.claude/skills/dmml-authoring@): a single
-- commit can never assert the same (subject, predicate) key twice.
-- 'DMML.MachineFacts.encodeMachine' emits exactly that shape for a
-- machine with more than one state, transition, guard, or effect
-- (@hasState@\/@hasTransition@\/@hasGuard@\/@hasEffect@, all genuinely
-- multi-valued) -- so every spawned machine's encoded facts get ONE
-- COMMIT EACH, never batched together. The ordinary (non-spawn)
-- resolved facts still batch into a single leading commit exactly as
-- 'renderFiredCommit' already does (reused directly, not
-- reimplemented) -- there is no new duplicate-key risk there, nothing
-- about ordinary assert\/retract resolution changed.
renderFiredCommits :: Text -> [ResolvedEffect] -> [Text]
renderFiredCommits verb effects =
  [primary | not (null [() | ResolvedAssert {} <- effects]) || not (null [() | ResolvedRetract {} <- effects])]
    ++ [renderFactAsCommit verb f | ResolvedSpawn m <- effects, f <- encodeMachine m]
    ++ [renderFactAsCommit verb f | ResolvedDormant m <- effects, f <- encodeDormant m]
  where
    primary = renderFiredCommit verb [e | e <- effects, not (isSpawn e)]
    isSpawn ResolvedSpawn {} = True
    isSpawn ResolvedDormant {} = True
    isSpawn _ = False

renderFactAsCommit :: Text -> FactStmt -> Text
renderFactAsCommit verb f =
  T.unlines $
    ["commit " <> verb]
      ++ ["  declare relation " <> p | PredIdent p <- [factPredicate f]]
      ++ [factLine]
  where
    subjText = T.intercalate "/" (nodeRefSegments (factSubject f))
    factLine = case factPredicate f of
      RdfType -> "  " <> subjText <> " :: a " <> renderValue (factValue f)
      PredIdent p -> "  " <> subjText <> " `" <> p <> "` " <> renderValue (factValue f)

-- | The other half of "a spawned machine renders to real, re-parseable
-- DMML Surface text" -- 'renderFiredCommit'\'s sibling for
-- 'ResolvedSpawn' payloads, since a machine definition is a DIFFERENT
-- top-level grammar production from a commit ('DMML.Ast.TopMachine' vs
-- 'DMML.Ast.TopCommit'), never a fact a commit could carry. Mirrors
-- 'SURFACE.md'\'s own documented machine grammar exactly (2-space
-- indent per nesting level, as the door\/12 example there shows) so
-- the output round-trips through 'DMML.Surface.parseMachineSurface' --
-- UNVERIFIED in this sandbox (no megaparsec available to actually run
-- that parser here; see this change's own PR description). Kept
-- alongside 'renderFiredCommits' above, not replaced by it -- a
-- human-readable @machine@ block is still worth having (inspection,
-- @--machine@ files for tools that want Surface text specifically),
-- 'renderFiredCommits' is the path that makes a spawned machine
-- immediately fireable without a re-parse.
renderFiredMachine :: MachineStmt -> Text
renderFiredMachine m =
  T.unlines $
    ["machine " <> renderNodeRef (machineNode m)]
      ++ ["  states"]
      ++ ["    " <> stateIdent s | s <- machineStates m]
      ++ [""]
      ++ concatMap renderTransitionBlock (machineTransitions m)
  where
    renderTransitionBlock t =
      [ "  transition " <> transitionIdent t <> "(" <> T.intercalate ", " (transitionParams t) <> ")"
      ]
        ++ [ "    " <> f <> " -> " <> to
           | Just f <- [transitionFrom t]
           , Just to <- [transitionTo t]
           ]
        ++ ["    " <> renderGuard g | g <- transitionGuards t]
        ++ ["    " <> renderEffect e | e <- transitionEffects t]
        ++ [""]

renderNodeRef :: NodeRef -> Text
renderNodeRef = T.intercalate "/" . nodeRefSegments

renderPatternTerm :: PatternTerm -> Text
renderPatternTerm TermSelf = "self"
renderPatternTerm (TermParam p) = "$" <> p
renderPatternTerm (TermNode n) = n
renderPatternTerm (TermVar v) = v

-- | @anchor \`predicate\` term (\`predicate\` term)*@ -- the exact
-- textual shape 'DMML.Surface.pPattern' parses, run in reverse.
renderPattern :: Pattern -> Text
renderPattern (Pattern anchor hops) =
  T.unwords (renderPatternTerm anchor : concatMap renderHop hops)
  where
    renderHop h = ["`" <> hopPredicate h <> "`", renderPatternTerm (hopTerm h)]

renderGuard :: GuardClause -> Text
renderGuard g =
  "guard " <> (if guardNegated g then "not " else "") <> renderPattern (existsPattern (guardExists g))

renderEffectValue :: EffectValue -> Text
renderEffectValue (EffectValueTerm t) = renderPatternTerm t
renderEffectValue (EffectValueLiteral lit) = renderValue (ValueLiteral lit)

-- | Always renders the GENERAL form (@assert term \`pred\` value@ \/
-- @retract term (\`pred\` term)* \`pred\` [value]@), never the old
-- bare @assert\/retract <ident>@ state sugar -- both forms parse to
-- the identical 'DMML.Ast.Effect' shape (a bare @assert unlocked@
-- lowers to exactly @EffectAssert TermSelf (PredIdent "state")
-- (EffectValueTerm (TermNode "unlocked"))@, per 'DMML.Ast.Effect'\'s
-- own doc comment), so rendering only the general form loses no
-- meaning; it's simply never worth reconstructing which surface
-- spelling an already-parsed 'Effect' originally used.
renderEffect :: Effect -> Text
renderEffect (EffectAssert subj predRef val) =
  "assert " <> renderPatternTerm subj <> " `" <> predText predRef <> "` " <> renderEffectValue val
renderEffect (EffectRetract subj hops predRef mVal) =
  "retract "
    <> T.unwords (renderPatternTerm subj : concatMap renderHop hops)
    <> " `"
    <> predText predRef
    <> "`"
    <> maybe "" ((" " <>) . renderEffectValue) mVal
  where
    renderHop h = ["`" <> hopPredicate h <> "`", renderPatternTerm (hopTerm h)]
renderEffect (EffectSpawn newNodeTerm templateRef) =
  "spawn " <> renderPatternTerm newNodeTerm <> " from " <> renderNodeRef templateRef
renderEffect (EffectGraft rootTerm scionTerm) =
  "graft " <> renderPatternTerm rootTerm <> " with " <> renderPatternTerm scionTerm
