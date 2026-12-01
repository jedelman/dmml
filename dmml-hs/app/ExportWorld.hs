{-# LANGUAGE OverloadedStrings #-}

-- | CLI: deploys a DMML world for a runtime that doesn't parse DMML. Jason,
-- 2026-11-30: "The core dmml machines should be locked on deployment. Our
-- world is simply operating the machines, and no one writes new ones in
-- game. That makes the interpreter simpler because no DMML authoring
-- happens at runtime."
--
-- Reads commit and machine files (classified the way render-snapshot
-- classifies them) and writes two files into the output directory:
--
--   machines.json  {"machines": [...]}, each machine in DMML's own JSON
--                  machine shape (the one 'DMML.FromJson.machineFromJson'
--                  reads), so a runtime needs no Surface parser.
--   world.json     {"facts": [[subject, predicate, value], ...]}, the
--                  commits materialized in order, every live alternative
--                  listed; value is {"node": t}, {"str": t}, {"num": t} or
--                  {"bool": b}.
--
-- The export is proven, not trusted: every machine's JSON is read back
-- through 'machineFromJson' and must equal the machine parsed from its
-- Surface text (spans aside). Any difference exits 1 and writes nothing.
--
-- Usage: export-world <out-dir> <file.dmml> [<file.dmml> ...]
module Main (main) where

import Data.Aeson (object, (.=))
import qualified Data.Aeson as A
import qualified Data.ByteString as BS
import qualified Data.ByteString.Lazy as BL
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as T
import qualified Data.Text.Encoding as TE
import System.Directory (createDirectoryIfMissing)
import System.Environment (getArgs)
import System.Exit (exitFailure)
import System.FilePath ((</>))
import Text.Megaparsec (errorBundlePretty)

import DMML.Ast hiding (Value)
import qualified DMML.Ast as D
import DMML.FromJson (machineFromJson)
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

predText :: PredicateRef -> Text
predText RdfType = "a"
predText (PredIdent p) = p

termJson :: PatternTerm -> A.Value
termJson TermSelf = object ["kind" .= ("self" :: Text)]
termJson (TermParam p) = object ["kind" .= ("param" :: Text), "value" .= p]
termJson (TermVar v) = object ["kind" .= ("var" :: Text), "value" .= v]
termJson (TermNode n) = object ["kind" .= ("node" :: Text), "value" .= n]

hopJson :: PatternHop -> A.Value
hopJson h = object ["predicate" .= hopPredicate h, "term" .= termJson (hopTerm h)]

effectValueJson :: EffectValue -> A.Value
effectValueJson (EffectValueTerm t) = termJson t
effectValueJson (EffectValueLiteral (LitString s)) = object ["kind" .= ("str" :: Text), "value" .= s]
effectValueJson (EffectValueLiteral (LitNumber n)) = object ["kind" .= ("number" :: Text), "value" .= n]
effectValueJson (EffectValueLiteral (LitBoolean b)) = object ["kind" .= ("boolean" :: Text), "value" .= b]

effectJson :: Effect -> A.Value
effectJson (EffectAssert s p v) =
  object ["kind" .= ("assert" :: Text), "subject" .= termJson s, "predicate" .= predText p, "value" .= effectValueJson v]
effectJson (EffectRetract s hops p mv) =
  object
    ( ["kind" .= ("retract" :: Text), "subject" .= termJson s, "hops" .= map hopJson hops, "predicate" .= predText p]
        ++ maybe [] (\v -> ["value" .= effectValueJson v]) mv
    )
effectJson (EffectSpawn n t) = object ["kind" .= ("spawn" :: Text), "newNode" .= termJson n, "template" .= nodeText t]
effectJson (EffectGraft r s) = object ["kind" .= ("graft" :: Text), "rootstock" .= termJson r, "scion" .= termJson s]

guardJson :: GuardClause -> A.Value
guardJson g =
  object
    [ "negated" .= guardNegated g
    , "exists"
        .= object
          [ "anchor" .= termJson (patternAnchor (existsPattern (guardExists g)))
          , "hops" .= map hopJson (patternHops (existsPattern (guardExists g)))
          ]
    ]

transitionJson :: TransitionDecl -> A.Value
transitionJson t =
  object
    ( [ "ident" .= transitionIdent t
      , "params" .= transitionParams t
      , "guards" .= map guardJson (transitionGuards t)
      , "effects" .= map effectJson (transitionEffects t)
      ]
        ++ maybe [] (\f -> ["from" .= f]) (transitionFrom t)
        ++ maybe [] (\to -> ["to" .= to]) (transitionTo t)
    )

machineJson :: MachineStmt -> A.Value
machineJson m =
  object
    [ "node" .= nodeText (machineNode m)
    , "states" .= [object ["ident" .= stateIdent s] | s <- machineStates m]
    , "transitions" .= map transitionJson (machineTransitions m)
    ]

-- Spans record where something was written; they don't change what a
-- machine does, and the two front-ends fill them differently.
unspan :: MachineStmt -> MachineStmt
unspan m =
  m
    { machineSpan = Span ""
    , machineStates = [s {stateSpan = Span ""} | s <- machineStates m]
    , machineTransitions =
        [ t
            { transitionSpan = Span ""
            , transitionGuards = [g {guardSpan = Span "", guardExists = (guardExists g) {existsSpan = Span ""}} | g <- transitionGuards t]
            }
        | t <- machineTransitions m
        ]
    }

valueJson :: D.Value -> A.Value
valueJson (ValueNode n) = object ["node" .= nodeText n]
valueJson (ValueLiteral (LitString s)) = object ["str" .= s]
valueJson (ValueLiteral (LitNumber n)) = object ["num" .= n]
valueJson (ValueLiteral (LitBoolean b)) = object ["bool" .= b]

main :: IO ()
main = do
  args <- getArgs
  case args of
    (out : paths@(_ : _)) -> do
      inputs <- mapM load paths
      let worlds = [c | World c <- inputs]
          machines = [m | Machine m <- inputs]
          snap = applyIdentifiedCommits "world" worlds
          bad =
            [ nodeText (machineNode m) <> ": " <> T.pack why
            | m <- machines
            , let encoded = TE.decodeUtf8 (BL.toStrict (A.encode (machineJson m)))
            , Just why <- [case machineFromJson encoded of
                             Left e -> Just ("JSON did not read back: " <> show e)
                             Right m' | unspan m' /= unspan m -> Just "read back as a different machine"
                             Right _ -> Nothing]
            ]
      if not (null bad)
        then mapM_ (putStrLn . ("export-world: " <>) . T.unpack) bad >> exitFailure
        else do
          createDirectoryIfMissing True out
          BL.writeFile (out </> "machines.json") (A.encode (object ["machines" .= map machineJson machines]))
          BL.writeFile
            (out </> "world.json")
            ( A.encode
                ( object
                    [ "facts"
                        .= [ A.toJSON [A.String s, A.String p, valueJson v]
                           | ((s, p), alts) <- Map.toList (snapshotFacts snap)
                           , (_, v) <- alternativeValues alts
                           ]
                    ]
                )
            )
          putStrLn
            ( "export-world: " <> show (length machines) <> " machines (each read back through machineFromJson, identical), "
                <> show (Map.size (snapshotFacts snap)) <> " facts from " <> show (length worlds) <> " commits"
            )
    _ -> putStrLn "usage: export-world <out-dir> <file.dmml> [<file.dmml> ...]" >> exitFailure
