{-# LANGUAGE OverloadedStrings #-}

-- | CLI: fires one named transition on a real machine against a real
-- world snapshot, and prints the resulting DMML Surface commit text --
-- Phase 3 of the 2026-09-03 authoring-tools plan ("machines should
-- govern all transitions... build phase 2/3 -- they're the same").
-- Prints nothing else on success: the point is that the printed commit
-- is real, re-parseable DMML, pipeable straight into @validate-commit@\/
-- @check-declared@\/@retro-gate@ the same way any hand-authored commit
-- is, not a description of what would happen.
--
-- UPDATED 2026-09-04 (jedelman/dmml#4): every @--world@ file is now
-- materialized WITH real provenance ('DMML.Materialize.
-- applyIdentifiedCommit'), its 'DMML.Ast.StrongRef' computed from the
-- file's own exact bytes ('DMML.LocalIdentity.localFileRef') -- not a
-- real atproto CID (see that module's own doc comment for why), but real
-- enough that a retract effect can cite it honestly and 'DMML.Fire' can
-- build an actual @consumes@ block instead of refusing outright.
--
-- UPDATED AGAIN 2026-09-04 (jedelman/dmml#5): 'DMML.Fire.fireTransition'
-- now gates every firing against a real machine SET, not just the one
-- being fired (so removing -- or adding -- facts can't silently strand
-- some other transition's guard). New repeatable @--machine@ flag adds
-- extra machines into that gate's scope, dual-parsed the same way
-- @app/RetroGate.hs@ already classifies a mixed file list; the firing
-- machine itself is always included too.
--
-- Usage: fire-transition <machine.dmml | machine/node> <transition> <verb>
--          [--world <file.dmml>]... [--machine <file.dmml>]...
--          [--param <name>=<value>]...
--
-- UPDATED 2026-11-30: the first argument may be a machine NODE instead of
-- a file, for a machine that lives in the world as facts (a prior spawn or
-- graft): it is decoded from the world snapshot, the way
-- 'DMML.Fire.fireTransitionFromFacts' does. Every fact-native machine in
-- the world also joins the known machine set the gate checks.
module Main (main) where

import qualified Data.ByteString as BS
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as T
import qualified Data.Text.Encoding as TE
import qualified Data.Text.IO as TIO
import System.Environment (getArgs)
import System.Exit (exitFailure)
import Text.Megaparsec (errorBundlePretty)

import DMML.Ast (MachineStmt, NodeRef (..), machineNode)
import DMML.MachineFacts (decodeMachineFromSnapshot, machineNodesInSnapshot)
import System.Directory (doesFileExist)
import DMML.Fire (FireError (..), ResolvedEffect (..), fireTransition, renderFiredCommits, renderFiredMachine)
import DMML.Guard (EvalContext (..))
import DMML.LocalIdentity (localFileRef)
import DMML.Materialize (IdentifiedCommit (..), applyIdentifiedCommits)
import DMML.Retroconsistency (BrokenGuard (..))
import DMML.Surface (parseCommitSurface, parseMachineSurface)

data Args = Args
  { argMachineFile :: FilePath
  , argTransition :: T.Text
  , argVerb :: T.Text
  , argWorldFiles :: [FilePath]
  , argMachineFiles :: [FilePath]
  , argParams :: [(T.Text, T.Text)]
  }

usage :: String
usage =
  "usage: fire-transition <machine.dmml> <transition> <verb>\n"
    ++ "         [--world <file.dmml>]... [--machine <file.dmml>]... [--param <name>=<value>]..."

parseArgs :: [String] -> Either String Args
parseArgs (machineFile : transition : verb : rest) = go rest [] [] []
  where
    go [] worlds knownMachines params =
      Right
        Args
          { argMachineFile = machineFile
          , argTransition = T.pack transition
          , argVerb = T.pack verb
          , argWorldFiles = reverse worlds
          , argMachineFiles = reverse knownMachines
          , argParams = reverse params
          }
    go ("--world" : f : more) worlds knownMachines params = go more (f : worlds) knownMachines params
    go ("--machine" : f : more) worlds knownMachines params = go more worlds (f : knownMachines) params
    go ("--param" : kv : more) worlds knownMachines params = case break (== '=') kv of
      (k, '=' : v) -> go more worlds knownMachines ((T.pack k, T.pack v) : params)
      _ -> Left ("--param expects name=value, got " <> kv)
    go (other : _) _ _ _ = Left ("unrecognized argument " <> other)
parseArgs _ = Left usage

nodeRefText :: NodeRef -> Text
nodeRefText = T.intercalate "/" . nodeRefSegments

main :: IO ()
main = do
  rawArgs <- getArgs
  case parseArgs rawArgs of
    Left err -> putStrLn err >> exitFailure
    Right args -> run args

run :: Args -> IO ()
run args = do
  identified <- mapM parseWorldFile (argWorldFiles args)
  extraMachines <- mapM parseKnownMachineFile (argMachineFiles args)
  let snap = applyIdentifiedCommits "world" identified
      -- Every machine that lives in the world as facts (a prior spawn or
      -- graft) is a known machine too: it can be fired, and the gate
      -- checks its guards. Added 2026-11-30, when the Greenstone engine
      -- found fact-native machines could only be fired through whatever
      -- Surface file a caller happened to keep, which for a node grafted
      -- twice is not the union its facts hold.
      factNative = [m | n <- machineNodesInSnapshot snap, Right m <- [decodeMachineFromSnapshot n snap]]
  isFile <- doesFileExist (argMachineFile args)
  machineOrErr <-
    if isFile
      then do
        machineSrc <- TIO.readFile (argMachineFile args)
        pure (either (\err -> Left (argMachineFile args <> ":\n" <> errorBundlePretty err)) Right (parseMachineSurface machineSrc))
      else
        pure
          ( either
              (\err -> Left ("fire-transition: refused -- the acting machine's structure could not be decoded from the snapshot's live facts: " <> show err))
              Right
              (decodeMachineFromSnapshot (NodeRef (T.splitOn "/" (T.pack (argMachineFile args)))) snap)
          )
  case machineOrErr of
    Left err -> putStrLn err >> exitFailure
    Right machine -> do
      let machines = Map.fromList [(nodeRefText (machineNode m), m) | m <- factNative ++ extraMachines ++ [machine]]
          selfNode = nodeRefText (machineNode machine)
          ctx = EvalContext {ctxSelfNode = selfNode, ctxParams = Map.fromList (argParams args)}
      case fireTransition machines machine (argTransition args) ctx snap of
        Left err -> putStrLn ("fire-transition: refused -- " <> describeError err) >> exitFailure
        Right effects -> do
          -- renderFiredCommits is the PRIMARY output: the ordinary
          -- facts commit (if any) followed by one commit per spawned
          -- machine's own encoded facts -- immediately re-applicable
          -- (as --world files) with no Surface-parser round-trip, and
          -- immediately visible to DMML.MachineFacts.candidateTransitions
          -- once applied. Multiple commits print separated by a blank
          -- line, matching how multiple --world files already read.
          mapM_ (\c -> TIO.putStr c >> TIO.putStr "\n") (renderFiredCommits (argVerb args) effects)
          -- Each spawned machine ALSO prints as a human-readable Surface
          -- @machine@ block -- an inspection/--machine-file convenience,
          -- not the path anything downstream needs; see renderFiredMachine's
          -- own doc comment for why both forms are kept.
          mapM_ (\spawned -> TIO.putStr "\n" >> TIO.putStr (renderFiredMachine spawned)) [m | ResolvedSpawn m <- effects]
  where
    parseWorldFile :: FilePath -> IO IdentifiedCommit
    parseWorldFile path = do
      raw <- BS.readFile path
      case parseCommitSurface (TE.decodeUtf8 raw) of
        Right c -> pure IdentifiedCommit {icRef = localFileRef path raw, icCommit = c}
        Left err -> putStrLn (path <> ":\n" <> errorBundlePretty err) >> exitFailure

    parseKnownMachineFile :: FilePath -> IO MachineStmt
    parseKnownMachineFile path = do
      src <- TIO.readFile path
      case parseMachineSurface src of
        Right m -> pure m
        Left err -> putStrLn (path <> ":\n" <> errorBundlePretty err) >> exitFailure

describeError :: FireError -> String
describeError FireNotDeclared = "no such transition declared on this machine"
describeError FireBlocked = "transition's guards do not currently hold"
describeError (FireUnresolvedSubject eff) = "an effect's subject term did not resolve: " <> show eff
describeError (FireUnresolvedValue eff) = "an effect's asserted value term did not resolve: " <> show eff
describeError (FireRetractNoSuchFact eff) =
  "a retract effect's (subject, predicate) has no live fact to retract: " <> show eff
describeError (FireRetractNoProvenance eff) =
  "a retract effect's (subject, predicate) has a live fact, but it carries no real provenance to cite"
    <> " (materialized without a real StrongRef -- pass it via --world so it gets one): "
    <> show eff
describeError (FireRetractAmbiguous eff) =
  "a retract effect's (subject, predicate) currently has more than one live alternative -- refusing"
    <> " rather than cite just one of several: "
    <> show eff
describeError (FireSpawnTemplateNotFound eff templateRef) =
  "a spawn effect's template is not among the known machines -- pass it via --machine: "
    <> show templateRef
    <> " ("
    <> show eff
    <> ")"
describeError (FireMachineDecodeError err) =
  "the acting machine's structure could not be decoded from the snapshot's live facts: " <> show err
describeError (FireGraftParentNotFound eff parent) =
  "a graft's parent is not a known machine: " <> T.unpack parent <> " (" <> show eff <> ")"
describeError (FireGraftPoolInvalid eff) =
  "the graft pool (pool/graft next) does not hold a whole number: " <> show eff
describeError (FireGraftNameTaken eff name) =
  "a graft's child name is already in use: " <> T.unpack name <> " (" <> show eff <> ")"
describeError FireGraftMoreThanOne =
  "more than one graft in one firing: each graft draws from the pool once"
describeError (FireWouldBreakConsistency broken) =
  "firing would break the following currently-held guard(s) elsewhere in the known machine set:\n"
    <> unlines
      [ "  " <> T.unpack (brokenMachine b) <> "'s " <> T.unpack (brokenTransition b)
          <> " (predicate " <> T.unpack (brokenPredicate b) <> ")"
      | b <- broken
      ]
