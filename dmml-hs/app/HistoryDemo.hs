{-# LANGUAGE OverloadedStrings #-}

-- | Real, executable proof for two rules set 2026-11-30, when the
-- consistency gate stopped refusing consumptions. Jason: "A fact can
-- only be consumed once but it can be used multiple times. Many animals
-- can be frightened by a hawk appearing on a perch, but the hawk can
-- only leave its perch once per landing on it."
--
-- 1. Backward inference reads the log
--    ('DMML.Retroconsistency.retroconsistencyInHistory'). A relay fires
--    because the keeper is at the volcano; the keeper's witnessing then
--    consumes that fact. Asked to explain the relay, retroconsistency
--    must find the fact in history, not imply it back. A fact consumed
--    before the relay's state was set, or one that never held, is still
--    implied.
-- 2. A fact is consumed once ('DMML.CitationIntegrity.consumedTwice').
--    The hawk leaving twice on one landing is caught; leaving once, or
--    landing again and leaving again, is not.
--
-- Every fired commit here comes from 'DMML.Fire.fireTransition' and
-- 'renderFiredCommit', the same path fire-transition uses.
module Main (main) where

import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as T
import qualified Data.Text.Encoding as TE
import System.Exit (exitFailure)

import DMML.Ast (MachineStmt, machineNode, nodeRefSegments)
import DMML.CitationIntegrity (ConsumedTwice (..), consumedTwice)
import DMML.Fire (fireTransition, renderFiredCommit)
import DMML.Guard (EvalContext (..))
import DMML.LocalIdentity (localFileRef)
import DMML.Materialize (IdentifiedCommit (..), applyIdentifiedCommits)
import DMML.Retroconsistency (RetroResult (..), retroconsistencyInHistory)
import DMML.Surface (parseCommitSurface, parseMachineSurface)

commitAt :: FilePath -> Text -> IO IdentifiedCommit
commitAt path src = case parseCommitSurface src of
  Right c -> pure IdentifiedCommit {icRef = localFileRef path (TE.encodeUtf8 src), icCommit = c}
  Left e -> failWith (path <> " did not parse: " <> show e)

machineFrom :: Text -> IO MachineStmt
machineFrom src = either (\e -> failWith ("machine did not parse: " <> show e)) pure (parseMachineSurface src)

nodeText :: MachineStmt -> Text
nodeText = T.intercalate "/" . nodeRefSegments . machineNode

fire :: [MachineStmt] -> MachineStmt -> Text -> [(Text, Text)] -> [IdentifiedCommit] -> FilePath -> IO IdentifiedCommit
fire known m t params history path =
  case fireTransition (Map.fromList [(nodeText k, k) | k <- known]) m t ctx (applyIdentifiedCommits "world" history) of
    Left err -> failWith ("firing " <> T.unpack t <> " was refused: " <> show err)
    Right effects -> commitAt path (renderFiredCommit "fires" effects)
  where
    ctx = EvalContext {ctxSelfNode = nodeText m, ctxParams = Map.fromList params}

failWith :: String -> IO a
failWith msg = putStrLn ("FAIL: " <> msg) >> exitFailure

expect :: String -> Bool -> IO ()
expect what ok = if ok then putStrLn ("ok: " <> what) else failWith what

world :: Text
world =
  "commit setup\n\
  \  declare relation at\n\
  \  declare relation state\n\
  \  npc/keeper `at` volcano/ashkar\n\
  \  watchtower/relay `state` idle\n"

relaySrc :: Text
relaySrc =
  "machine watchtower/relay\n\
  \  states\n\
  \    idle\n\
  \    relaying\n\
  \\n\
  \  transition relay()\n\
  \    idle -> relaying\n\
  \    guard npc/keeper `at` volcano/ashkar\n\
  \    retract idle\n\
  \    assert relaying\n"

keeperSrc :: Text
keeperSrc =
  "machine npc/keeper\n\
  \  states\n\
  \    watching\n\
  \\n\
  \  transition move(here, there)\n\
  \    guard self `at` $here\n\
  \    retract self `at` $here\n\
  \    assert self `at` $there\n"

hawkSrc :: Text
hawkSrc =
  "machine hawk/one\n\
  \  states\n\
  \    hunting\n\
  \\n\
  \  transition leave(perch)\n\
  \    guard self `at` $perch\n\
  \    retract self `at` $perch\n"

main :: IO ()
main = do
  relay <- machineFrom relaySrc
  keeper <- machineFrom keeperSrc
  hawk <- machineFrom hawkSrc
  let known = [relay, keeper]
      relayCtx = EvalContext {ctxSelfNode = "watchtower/relay", ctxParams = Map.empty}
      explain = retroconsistencyInHistory relay "relay" relayCtx
  w <- commitAt "00-world.dmml" world

  putStrLn "== backward inference reads the log"
  fired <- fire known relay "relay" [] [w] "01-relay.dmml"
  expect "while the keeper is still there, the relay is explained by the present" $
    fmap snd (explain [w, fired]) == Just Nothing && fmap fst (explain [w, fired]) == Just AlreadyConsistent
  moved <- fire known keeper "move" [("here", "volcano/ashkar"), ("there", "road/north")] [w, fired] "02-move.dmml"
  expect "after the keeper's move consumes the fact, the relay is explained by history (the commit that set its state)" $
    explain [w, fired, moved] == Just (AlreadyConsistent, Just 1)

  movedFirst <- fire known keeper "move" [("here", "volcano/ashkar"), ("there", "road/north")] [w] "01-move.dmml"
  authored <- commitAt "02-relaying.dmml" "commit authors\n  declare relation state\n  watchtower/relay `state` relaying\n"
  expect "a fact consumed BEFORE the relay's state was set did not hold then, so it is still implied" $
    case explain [w, movedFirst, authored] of
      Just (Implied _, Nothing) -> True
      _ -> False
  bare <- commitAt "00-bare.dmml" "commit setup\n  declare relation state\n  watchtower/relay `state` relaying\n"
  expect "a fact that never held is implied, as before" $
    case explain [bare] of
      Just (Implied _, Nothing) -> True
      _ -> False

  putStrLn "== a fact is consumed once"
  landed <- commitAt "00-land.dmml" "commit lands\n  declare relation at\n  hawk/one `at` perch/oak\n"
  left <- fire [hawk] hawk "leave" [("perch", "perch/oak")] [landed] "01-leave.dmml"
  expect "leaving once is fine" $ null (consumedTwice (map icCommit [landed, left]))
  let again = icCommit left
  expect "leaving twice on one landing is caught" $
    case consumedTwice (map icCommit [landed, left] ++ [again]) of
      [ConsumedTwice _ _ (1, 2)] -> True
      _ -> False
  relanded <- commitAt "02-land.dmml" "commit lands\n  declare relation at\n  hawk/one `at` perch/oak\n"
  leftAgain <- fire [hawk] hawk "leave" [("perch", "perch/oak")] [landed, left, relanded] "03-leave.dmml"
  expect "landing again and leaving again is fine: a new landing, a new citation" $
    null (consumedTwice (map icCommit [landed, left, relanded, leftAgain]))
  putStrLn "PASS"
