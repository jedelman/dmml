{-# LANGUAGE OverloadedStrings #-}

-- | The Greenstone lore depth check. Reads a lore world (commit files, in
-- order) and its machines through dmml-hs's own parser and materializer,
-- then checks the rule Jason set on 2026-11-30: "every detail has to ask a
-- question that's answered two levels deep, and the cross connections
-- become denser - the deeper the layers the more questions a fact
-- answers." Knowledge is held per beast (a knowing: holder, of, from), so
-- it also reports who knows what, and checks that nobody starts out
-- holding the deep.
--
-- Run from dmml-hs/ (so the dmml-hs library is in scope):
--   cabal exec -- runghc examples/greenstone-lore/CheckDepth.hs <file.dmml>...
-- Files are classified the way render-snapshot classifies them: a file
-- that parses as a commit is world, one that parses as a machine is a
-- revelation machine. Exit 0 when every rule holds, 1 otherwise.
module Main (main) where

import qualified Data.ByteString as BS
import Data.List (intercalate, sortOn)
import qualified Data.Map.Strict as Map
import Data.Maybe (fromMaybe, mapMaybe)
import qualified Data.Set as Set
import Data.Text (Text)
import qualified Data.Text as T
import qualified Data.Text.Encoding as TE
import System.Environment (getArgs)
import System.Exit (exitFailure, exitSuccess)
import Text.Megaparsec (errorBundlePretty)
import Text.Printf (printf)

import DMML.Ast
import DMML.LocalIdentity (localFileRef)
import DMML.Materialize (IdentifiedCommit (..), WorldSnapshot (..), alternativeValues, applyIdentifiedCommits)
import DMML.Surface (parseCommitSurface, parseMachineSurface)

data Input = World IdentifiedCommit | Machine MachineStmt

load :: FilePath -> IO Input
load path = do
  raw <- BS.readFile path
  let src = TE.decodeUtf8 raw
  case parseCommitSurface src of
    Right c -> pure (World IdentifiedCommit {icRef = localFileRef path raw, icCommit = c})
    Left commitErr -> case parseMachineSurface src of
      Right m -> pure (Machine m)
      Left _ -> putStrLn (path <> ":\n" <> errorBundlePretty commitErr) >> exitFailure

nodeText :: NodeRef -> Text
nodeText = T.intercalate "/" . nodeRefSegments

valueText :: Value -> Text
valueText (ValueNode n) = nodeText n
valueText (ValueLiteral (LitNumber t)) = t
valueText (ValueLiteral (LitString t)) = t
valueText (ValueLiteral (LitBoolean b)) = if b then "true" else "false"

data Lore = Lore
  { values :: Text -> Text -> [Text]
  , conflicts :: [(Text, Text, Int)]
  , subjects :: [Text]
  , pairs :: [(Text, Text, Text)]
  }

mkLore :: WorldSnapshot -> Lore
mkLore snap =
  Lore
    { values = \s p -> maybe [] (map (valueText . snd) . alternativeValues) (Map.lookup (s, p) facts)
    , conflicts = [(s, p, n) | ((s, p), alts) <- Map.toList facts, let n = length (alternativeValues alts), n > 1]
    , subjects = Set.toList (Set.fromList [s | (s, _) <- Map.keys facts])
    , pairs = [(s, p, valueText v) | ((s, p), alts) <- Map.toList facts, (_, v) <- alternativeValues alts]
    }
  where
    facts = snapshotFacts snap

one :: Lore -> Text -> Text -> Maybe Text
one lore s p = case values lore s p of
  [v] -> Just v
  _ -> Nothing

ofKind :: Lore -> Text -> [Text]
ofKind lore k = [s | s <- subjects lore, k `elem` values lore s "a"]

data Rule = Rule {ruleName :: String, ruleProblems :: [String]}

main :: IO ()
main = do
  paths <- getArgs
  if null paths then putStrLn "usage: CheckDepth.hs <file.dmml>..." >> exitFailure else pure ()
  inputs <- mapM load paths
  let worlds = [c | World c <- inputs]
      machines = [m | Machine m <- inputs]
      lore = mkLore (applyIdentifiedCommits "world" worlds)
      details = ofKind lore "kind/detail"
      facts = ofKind lore "kind/fact"
      questions = ofKind lore "kind/question"
      kindOf n = fromMaybe "?" (one lore n "a")
      layerOf n
        | kindOf n == "kind/detail" = Just 0
        | otherwise = one lore n "layer" >>= \t -> case reads (T.unpack t) of
            [(i, "")] -> Just (i :: Int)
            _ -> Nothing
      askerOf q = one lore q "askedBy"
      answerOf q = one lore q "answeredBy"
      isOpen q = values lore q "left" == ["status/open"]
      asked n = [q | q <- questions, askerOf q == Just n]
      answering f = [q | q <- questions, answerOf q == Just f]
      answerLayer q = answerOf q >>= layerOf
      factsAt l = [f | f <- facts, layerOf f == Just l]
      regionOf d = fromMaybe "?" (one lore d "at")
      -- every detail whose questions lead, through any chain of answers, to this fact
      reach :: Text -> Set.Set Text
      reach f = go Set.empty f
        where
          go seen x
            | x `Set.member` seen = Set.empty
            | otherwise =
                Set.unions
                  [ case askerOf q of
                      Just a | kindOf a == "kind/detail" -> Set.singleton a
                      Just a -> go (Set.insert x seen) a
                      Nothing -> Set.empty
                  | q <- answering x
                  ]
      mean xs = if null xs then 0 else fromIntegral (sum xs) / fromIntegral (length xs) :: Double
      machineOf f = [m | m <- machines, nodeText (machineNode m) == f]
      -- what a revelation asks for: a literal anchor, or the literal an `of` hop names
      guardAnchors t =
        [ n
        | GuardClause {guardNegated = False, guardExists = ExistsExpr {existsPattern = Pattern {patternAnchor = a, patternHops = hs}}} <- transitionGuards t
        , n <- case (a, hs) of
            (TermNode x, _) -> [x]
            (TermParam _, [PatternHop "of" (TermNode x)]) -> [x]
            _ -> []
        ]
      knowings = [s | s <- subjects lore, values lore s "holder" /= []]
      holders = Set.toList (Set.fromList [h | k <- knowings, Just h <- [one lore k "holder"]])
      heldFromStart f = [k | k <- knowings, one lore k "of" == Just f, values lore k "from" == []]
      loreSubject s = s `elem` (details ++ facts ++ questions ++ knowings) || kindOf s == "kind/beast"
      negatedGuards t = [() | GuardClause {guardNegated = True} <- transitionGuards t]
      say = T.unpack

      wellFormed =
        Rule "Well formed: one value per key, one asker and one answer (or left open) per question" $
          [ say s <> " . " <> say p <> " has " <> show n <> " live alternatives" | (s, p, n) <- conflicts lore, loreSubject s ]
            ++ [ say q <> " has no asker" | q <- questions, askerOf q == Nothing ]
            ++ [ say q <> " is asked by " <> say a <> ", which is neither a detail nor a fact"
               | q <- questions, Just a <- [askerOf q], kindOf a `notElem` ["kind/detail", "kind/fact"] ]
            ++ [ say q <> " is both answered and left open" | q <- questions, isOpen q, answerOf q /= Nothing ]
            ++ [ say q <> " is neither answered nor left open" | q <- questions, not (isOpen q), answerOf q == Nothing ]
            ++ [ say q <> " is answered by " <> say a <> ", which is not a fact" | q <- questions, Just a <- [answerOf q], kindOf a /= "kind/fact" ]
            ++ [ say n <> " has no text or no source" | n <- details ++ facts ++ questions, one lore n "text" == Nothing || one lore n "source" == Nothing ]
            ++ [ say f <> " has no layer from 1 to 3" | f <- facts, maybe True (\l -> l < 1 || l > 3) (layerOf f) ]

      twoDeep =
        Rule "Two deep: every detail asks a question answered at layer 2 or deeper" $
          [ say d <> " asks nothing answered below layer 1" | d <- details, not (any (\q -> maybe False (>= 2) (answerLayer q)) (asked d)) ]

      keepsGoing =
        Rule "Keeps going: every layer-1 and layer-2 fact asks a question the deep answers" $
          [ say f <> " (layer " <> show l <> ") asks nothing answered at layer 3"
          | f <- facts, Just l <- [layerOf f], l < 3, not (any (\q -> answerLayer q == Just 3) (asked f)) ]

      askedFor =
        Rule "Asked for: every fact answers at least one question" $
          [ say f <> " answers no question" | f <- facts, null (answering f) ]

      denser =
        Rule "Denser: questions answered per fact rise with depth; each deep fact answers two or more, from two or more askers" $
          [ printf "mean answers at layer %d (%.2f) is not below layer %d (%.2f)" a ma b mb
          | (a, b) <- [(1, 2), (2, 3)]
          , let ma = mean (map (length . answering) (factsAt a))
          , let mb = mean (map (length . answering) (factsAt b))
          , ma >= mb ]
            ++ [ say f <> " answers " <> show (length qs) <> " question(s) from " <> show (Set.size askers) <> " asker(s)"
               | f <- factsAt 3, let qs = answering f, let askers = Set.fromList (mapMaybe askerOf qs), length qs < 2 || Set.size askers < 2 ]

      wider =
        Rule "Wider: the details that lead to a fact grow with depth" $
          [ printf "mean reach at layer %d (%.2f) is not below layer %d (%.2f)" a ra b rb
          | (a, b) <- [(1, 2), (2, 3)]
          , let ra = mean (map (Set.size . reach) (factsAt a))
          , let rb = mean (map (Set.size . reach) (factsAt b))
          , ra >= rb ]

      unsaid =
        Rule "Never said: deep facts are put together from two or more facts, never heard or read, and nobody starts out holding one; shallower facts come from the world, or from someone who already holds them" $
          concat
            [ case machineOf f of
                [m] ->
                  [ say f <> "'s " <> say (transitionIdent t) <> ": " <> problem
                  | t <- machineTransitions m
                  , let anchors = guardAnchors t
                  , let kinds = map kindOf anchors
                  , let nFacts = length (filter (== "kind/fact") kinds)
                  , let nSaid = length (filter (`elem` ["kind/line", "kind/book"]) kinds)
                  , let nWorld = length (filter (`elem` ["kind/detail", "kind/line", "kind/book"]) kinds)
                  , problem <-
                      [ "has a negated guard" | not (null (negatedGuards t)) ]
                        ++ ( if layerOf f == Just 3
                              then [ "rests on " <> show nFacts <> " fact(s), needs two" | nFacts < 2 ]
                                ++ [ "is told outright by a line or a book" | nSaid > 0 ]
                              else [ "has no detail, line or book behind it" | nWorld == 0 ] )
                        ++ [ "guards on " <> say a <> ", which is no detail, line, book or fact"
                           | a <- anchors, kindOf a `notElem` ["kind/detail", "kind/line", "kind/book", "kind/fact"] ]
                  ]
                    ++ [ say f <> "'s machine has no transition" | null (machineTransitions m) ]
                [] | layerOf f /= Just 3, not (null (heldFromStart f)) -> []
                [] -> [ say f <> " has no revelation machine, and nobody holds it from the start" ]
                ms -> [ say f <> " has " <> show (length ms) <> " revelation machines, not one" ]
            | f <- facts ]
            ++ [ say k <> " holds the deep fact " <> say f <> " from the start" | f <- factsAt 3, k <- heldFromStart f ]

      rules = [wellFormed, twoDeep, keepsGoing, askedFor, denser, wider, unsaid]

  printf "Greenstone lore: %d details, %d facts, %d questions (%d left open), %d revelation machines, %d other machines\n\n"
    (length details) (length facts) (length questions) (length (filter isOpen questions))
    (length [m | m <- machines, nodeText (machineNode m) `elem` facts])
    (length [m | m <- machines, nodeText (machineNode m) `notElem` facts])
  putStrLn "layer  facts  answers/fact  reach/fact  regions/fact"
  mapM_
    ( \l -> do
        let fs = factsAt l
        printf "  %d    %5d  %12.2f  %10.2f  %12.2f\n" l (length fs)
          (mean (map (length . answering) fs))
          (mean (map (Set.size . reach) fs))
          (mean (map (Set.size . Set.map regionOf . reach) fs))
    )
    [1, 2, 3 :: Int]
  putStrLn ""
  putStrLn "Who knows what (facts by layer; things seen; events; told by others):"
  mapM_
    ( \h -> do
        let mine = [k | k <- knowings, one lore k "holder" == Just h]
            ofs = mapMaybe (\k -> one lore k "of") mine
            at l = length [f | f <- ofs, f `elem` facts, layerOf f == Just l]
            told = length [k | k <- mine, Just src <- [one lore k "from"], kindOf src == "kind/beast"]
        printf "  %-16s %2d %2d %2d   seen %2d   events %d   told %d\n" (say h) (at 1) (at 2) (at 3)
          (length [x | x <- ofs, kindOf x `elem` ["kind/detail", "kind/book"]])
          (length [x | x <- ofs, one lore x "kind" == Just "event/fall"]) told
    )
    holders
  putStrLn ""
  putStrLn "The deep, and what leads to it:"
  mapM_
    ( \f -> do
        let r = reach f
        printf "  %-22s answers %d, reached from %d details in %s\n" (say f) (length (answering f)) (Set.size r)
          (intercalate ", " (map say (Set.toList (Set.map regionOf r))))
    )
    (sortOn (negate . Set.size . reach) (factsAt 3))
  putStrLn ""
  putStrLn "Left open on purpose:"
  mapM_ (\q -> printf "  %s (asked by %s): %s\n" (say q) (say (fromMaybe "?" (askerOf q))) (say (fromMaybe "" (one lore q "text")))) (filter isOpen questions)
  putStrLn ""
  let bySource k = length [n | n <- details ++ facts ++ questions, one lore n "source" == Just k]
  printf "Sources: %d from the game, %d from the design record, %d proposed here\n\n" (bySource "source/game") (bySource "source/design") (bySource "source/proposed")
  mapM_
    ( \r -> case ruleProblems r of
        [] -> putStrLn ("PASS  " <> ruleName r)
        ps -> putStrLn ("FAIL  " <> ruleName r) >> mapM_ (putStrLn . ("        " <>)) ps
    )
    rules
  if all (null . ruleProblems) rules then exitSuccess else exitFailure
