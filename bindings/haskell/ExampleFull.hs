-- Canonical libsqlite3 flow in Haskell (see bindings/README.md, CONTRACT.md).
--
-- Build: ghc -O2 ExampleFull.hs LibSqlite.hs -L<dir> -lsqlite3
-- Run:   LD_LIBRARY_PATH=<dir> ./examplefull
-- Exit code = number of failed checks (0 on success).

module Main (main) where

import LibSqlite

import Control.Monad (forM_, unless, when)
import Data.Bits ((.&.))
import qualified Data.ByteString as BS
import Data.IORef
import Data.List (isInfixOf)
import Data.Maybe (fromMaybe)
import Data.Word (Word8)
import Foreign.C.Types (CInt(..), CChar)
import Foreign.Marshal.Alloc (alloca, allocaBytes)
import Foreign.Marshal.Array (peekArray, newArray)
import Foreign.Ptr (nullPtr, castPtr)
import Foreign.Storable (peekElemOff, poke, peek)
import System.Directory (doesFileExist, removeFile)
import System.Exit (exitWith, ExitCode(..))
import System.IO
import Text.Printf (printf)

main :: IO ()
main = do
    hSetEncoding stdout utf8
    checksRef <- newIORef (0 :: Int)
    failuresRef <- newIORef (0 :: Int)
    let check cond msg = do
            modifyIORef checksRef (+1)
            c <- pure cond
            putStrLn ((if c then "  ok   - " else "  FAIL - ") ++ msg)
            unless c (modifyIORef failuresRef (+1))

    let db = "haskell_demo.db"
        fixture = "haskell_fixture.bin"
        oversize = "haskell_oversize.bin"
    forM_ [db, fixture, oversize] $ \f -> removeIf f
    fixtureWrite fixture 1024
    fixtureWrite oversize 2048

    putStrLn "libsqlite3 Haskell binding"
    v <- peekMaybe =<< sqliteCoreVersion
    e <- peekMaybe =<< sqliteCoreSqliteVersion
    printf "  library %s / engine %s\n" (maybe "" id v) (maybe "" id e)

    -- ---- 1. open ----------------------------------------------------
    rc <- newArray [0]
    handle <- cstr db (`sqliteCoreOpenOrCreate` rc)
    rcVal <- peekElemOff rc 0 :: IO CInt
    check (handle /= nullPtr && rcVal == sqliteOk) "open_or_create"

    -- ---- 2. DDL -----------------------------------------------------
    withErrBuf 256 $ \err errLen ->
        cstr "CREATE TABLE person(id INTEGER PRIMARY KEY, name TEXT, data BLOB)"
            (\sql -> do
                rc0 <- sqliteCoreExecuteCommand handle sql err errLen
                check (rc0 == sqliteOk) "create table")

    -- ---- 3. named parameters ----------------------------------------
    let idText = "id" :: String
        nameText = "name" :: String
        valueText = "Ada" :: String
    cstr idText $ \idName ->
        cstr nameText $ \nameName ->
        cstr valueText $ \valueName -> do
            let p1 = Param { pName = idName, pNoInsensitive = 0, pType = typeInt
                           , pDirection = directionInput, pValue = VInt 42 }
                p2 = Param { pName = nameName, pNoInsensitive = 0
                           , pType = typeText, pDirection = directionInput
                           , pValue = VBlob valueName (-1) 0 }
            withParams [p1, p2] $ \pp n ->
                withErrBuf 256 $ \err errLen ->
                cstr "INSERT INTO person(id, name) VALUES (:id, :name)"
                    (\sql -> do
                        rc1 <- sqliteCoreExecuteNonQuery handle sql pp n err errLen
                        check (rc1 == 1) "named parameter insert")

    -- ---- 4. reader --------------------------------------------------
    seen <- newIORef (0 :: Int)
    cb <- mkRowCallback $ \_stmt _cols hasrows _ctx -> do
        when (hasrows /= 0) (modifyIORef seen (+1))
        return 0
    rows <- cstr "SELECT id, name FROM person ORDER BY id" $ \sql ->
        withErrBuf 256 $ \err errLen ->
        sqliteCoreExecuteReader handle sql nullPtr 0 cb nullPtr err errLen
    seenRows <- readIORef seen
    check (rows == 1 && seenRows == 1) "reader visits the row"

    -- a non-zero callback return aborts the iteration (CONTRACT.md §7)
    stopped <- newIORef (0 :: Int)
    stopCb <- mkRowCallback $ \_stmt _cols _hasrows _ctx -> do
        modifyIORef stopped (+1)
        return 1
    _ <- cstr "SELECT id, name FROM person ORDER BY id" $ \sql ->
        withErrBuf 256 $ \err errLen ->
        sqliteCoreExecuteReader handle sql nullPtr 0 stopCb nullPtr err errLen
    stoppedRows <- readIORef stopped
    check (stoppedRows == 1) "a non-zero callback return aborts the reader"

    -- ---- 5. scalar --------------------------------------------------
    let outScalar = Param { pName = nullPtr, pNoInsensitive = 0, pType = typeNull
                          , pDirection = directionInput
                          , pValue = VBlob nullPtr 0 0 }
    s1 <- alloca $ \p -> do
        poke p outScalar
        r <- cstr "SELECT COUNT(*) FROM person" $ \sql ->
             withErrBuf 256 $ \err errLen ->
             sqliteCoreExecuteScalar handle sql nullPtr 0 p err errLen
        val <- peek p
        return (r, val)
    check (fst s1 == sqliteOk && pType (snd s1) == typeInt &&
           pValue (snd s1) == VInt 1) "scalar counts rows"

    s2 <- alloca $ \p -> do
        poke p outScalar
        r <- cstr "SELECT name FROM person WHERE 1 = 0" $ \sql ->
             withErrBuf 256 $ \err errLen ->
             sqliteCoreExecuteScalar handle sql nullPtr 0 p err errLen
        val <- peek p
        return (r, val)
    -- an aggregate always returns a row, so the empty case needs a column
    -- query - and even then the library reports SQLITE_OK with TYPE_NULL
    check (fst s2 == sqliteOk && pType (snd s2) == typeNull)
        "scalar over an empty result set is SQLITE_OK with TYPE_NULL"

    s3 <- alloca $ \p -> do
        poke p outScalar
        _ <- cstr "SELECT 2.5" $ \sql ->
             withErrBuf 256 $ \err errLen ->
             sqliteCoreExecuteScalar handle sql nullPtr 0 p err errLen
        peek p
    check (pType s3 == typeDouble && pValue s3 == VDouble 2.5)
        "scalar reads a DOUBLE"

    -- TEXT: the library needs max_len > len and NUL-terminates without
    -- counting the NUL, so a sink sized exactly to the value is one byte short
    textResult <- allocaBytes 256 $ \sink ->
        alloca $ \p -> do
            poke p outScalar { pValue = VBlob (castPtr sink) 0 256 }
            r <- cstr "SELECT name FROM person WHERE id = 42" $ \sql ->
                 withErrBuf 256 $ \err errLen ->
                 sqliteCoreExecuteScalar handle sql nullPtr 0 p err errLen
            val <- peek p
            return (r, val, sink)
    let (r4, v4, sink4) = textResult
    case pValue v4 of
        VBlob _ len _ -> do
            bytes <- peekArray (fromIntegral len) sink4 :: IO [CChar]
            check (r4 == sqliteOk && pType v4 == typeText && len == 3 &&
                   map (toEnum . fromIntegral) bytes == "Ada")
                "scalar reads TEXT"
        _ -> check False "scalar reads TEXT"

    tightResult <- allocaBytes 3 $ \sink ->
        alloca $ \p -> do
            poke p outScalar { pValue = VBlob (castPtr sink) 0 3 }
            _ <- cstr "SELECT name FROM person WHERE id = 42" $ \sql ->
                 withErrBuf 256 $ \err errLen ->
                 sqliteCoreExecuteScalar handle sql nullPtr 0 p err errLen
            peek p
    case pValue tightResult of
        VBlob _ len _ -> check (len == 0)
            "a sink sized to the value leaves it unwritten"
        _ -> check False "a sink sized to the value leaves it unwritten"

    -- ---- 6. reader to json -------------------------------------------
    (rows6, doc) <- alloca $ \jsonOut -> do
        poke jsonOut nullPtr
        r <- cstr "SELECT id, name FROM person ORDER BY id" $ \sql ->
             withErrBuf 256 $ \err errLen ->
             sqliteCoreExecuteReaderToJson handle sql nullPtr 0 jsonOut err errLen
        s <- fromMaybe "" <$> (takeCString =<< peek jsonOut)
        return (r, s)
    check (rows6 == 1 && take 1 doc == "[" &&
           isInfixOf "\"id\": 42" doc && isInfixOf "\"name\": \"Ada\"" doc)
        "reader to json"
    putStrLn ("  json: " ++ doc)

    -- ---- 7. insert json ----------------------------------------------
    r7 <- cstr "person" $ \table ->
        cstr "[{\"id\": 2, \"name\": \"Line1\"}, {\"id\": 3, \"name\": \"Line2\"}]"
            (\json -> withErrBuf 256 $ \err errLen ->
                sqliteCoreInsertJson handle table json err errLen)
    check (r7 == 2) "insert_json batch"

    r7u <- cstr "person" $ \table ->
        cstr "[{\"id\": 2, \"name\": \"Updated\"}, {\"id\": 3, \"name\": \"Updated\"}]"
            (\json -> cstr "id" $ \keyColumn ->
                withErrBuf 256 $ \err errLen ->
                    sqliteCoreUpdateJson handle table json keyColumn err errLen)
    check (r7u == 2) "update_json batch"

    s7u <- alloca $ \p -> do
        poke p outScalar
        _ <- cstr "SELECT COUNT(*) FROM person WHERE name = 'Updated'" $ \sql ->
             withErrBuf 256 $ \err errLen ->
             sqliteCoreExecuteScalar handle sql nullPtr 0 p err errLen
        peek p
    check (pValue s7u == VInt 2) "update_json updated both rows"

    -- ---- 8. blob write / read ----------------------------------------
    written <- newArray [0 :: CInt]
    let fixtureSize = 1024 :: Int
    r8 <- cstr "person" $ \table ->
        cstr "data" $ \column ->
        cstr fixture $ \path ->
        withErrBuf 256 $ \err errLen ->
        sqliteCoreInsertBlob handle table column 2 path 0 written err errLen
    w8 <- peekElemOff written 0 :: IO CInt
    check (r8 == 1024 && w8 == 1024) "insert_blob streams the file"

    copied <- newArray [0 :: CInt]
    sinkBytes <- allocaBytes fixtureSize $ \dest -> do
        r <- cstr "SELECT data FROM person WHERE id = 2" $ \sql ->
             sqliteCoreGetBlob handle sql (castPtr dest)
                 (fromIntegral fixtureSize) copied
        c <- peekElemOff copied 0 :: IO CInt
        got <- peekArray (fromIntegral c) dest :: IO [Word8]
        return (r, c, got)
    let (r9, c9, gotBytes) = sinkBytes
    originalBytes <- fixtureBytes fixture fixtureSize
    check (r9 == sqliteOk && fromIntegral c9 == fixtureSize &&
       gotBytes == originalBytes)
        "get_blob reads it back"
    check (gotBytes == originalBytes) "byte-for-byte round trip"

    rid <- sqliteCoreLastInsertRowid handle
    check (rid > 0) "last_insert_rowid"

    -- ---- 9. transactions ---------------------------------------------
    rCommit <- withErrBuf 256 $ \err errLen ->
        sqliteCoreCommitTransaction handle err errLen
    check (rCommit /= sqliteOk) "commit without transaction fails"
    rBegin <- withErrBuf 256 $ \err errLen ->
        sqliteCoreBeginTransaction handle err errLen
    check (rBegin == 1) "begin"
    _ <- cstr "INSERT INTO person(name) VALUES ('Temp')" $ \sql ->
        withErrBuf 256 $ \err errLen ->
        sqliteCoreExecuteNonQuery handle sql nullPtr 0 err errLen
    rRollback <- withErrBuf 256 $ \err errLen ->
        sqliteCoreRollbackTransaction handle err errLen
    check (rRollback == 1) "rollback"

    s10 <- alloca $ \p -> do
        poke p outScalar
        _ <- cstr "SELECT COUNT(*) FROM person" $ \sql ->
             withErrBuf 256 $ \err errLen ->
             sqliteCoreExecuteScalar handle sql nullPtr 0 p err errLen
        peek p
    check (pValue s10 == VInt 3) "the count is back to 3 after rollback"

    -- ---- 10. update blob, too big ------------------------------------
    r11 <- cstr "person" $ \table ->
        cstr "data" $ \column ->
        cstr oversize $ \path ->
        withErrBuf 256 $ \err errLen ->
        sqliteCoreUpdateBlob handle table column 2 path 0 written err errLen
    check (r11 == blobTooSmall) "update_blob refuses to exceed the column"

    -- ---- 11. open readonly on a missing file --------------------------
    rcMissing <- newArray [0 :: CInt]
    hMissing <- cstr "missing.db" (`sqliteCoreOpenReadonly` rcMissing)
    rcMissingVal <- peekElemOff rcMissing 0 :: IO CInt
    check (hMissing == nullPtr && rcMissingVal == sqliteCantopen)
        "open missing file fails"

    -- ---- 12. multi-statement guard -----------------------------------
    r12 <- withErrBuf 256 $ \err errLen ->
        cstr "SELECT 1; SELECT 2" $ \sql ->
        sqliteCoreExecuteNonQuery handle sql nullPtr 0 err errLen
    check (r12 == sqliteMisuse) "multi-statement rejected"

    s13 <- alloca $ \p -> do
        poke p outScalar
        r <- cstr "SELECT 1; SELECT 2" $ \sql ->
             withErrBuf 256 $ \err errLen ->
             sqliteCoreExecuteScalar handle sql nullPtr 0 p err errLen
        return r
    check (s13 == sqliteMisuse) "scalar also rejects multi-statement text"

    -- ---- 13. the three one-liner diagnostics --------------------------
    -- error_code mirrors the *engine's* last result, and the guard above
    -- never reaches the engine, so provoke a real engine failure first.
    _ <- withErrBuf 256 $ \err errLen ->
        cstr "SELECT * FROM no_such_table" $ \sql ->
        sqliteCoreExecuteNonQuery handle sql nullPtr 0 err errLen
    ec <- sqliteCoreErrorCode handle
    check (ec /= 0) "error_code reports the failure"
    ece <- sqliteCoreErrorCodeExtended handle
    check (ece /= 0) "error_code_extended reports the failure"
    msg <- peekMaybe =<< sqliteCoreErrorMessage handle
    check (maybe False (not . null) msg) "error_message reports the last failure"
    rTimeout <- sqliteCoreSetBusyTimeout handle 1000
    check (rTimeout == 1) "set_busy_timeout"

    -- string helpers
    joined <- cstr "lib" $ \a ->
        cstr "sqlite" $ \b -> takeCString =<< sqliteCoreStringConcat a b
    check (joined == Just "libsqlite") "string_concat"
    _ <- cstr "%d-%s" $ \fmt ->
        cstr "x" $ \s -> takeCString =<< sqliteCoreStringFormat fmt 42 s
    cleaned <- cstr ":id" $ \p -> peekMaybe =<< sqliteCoreParamCleanPrefix p
    check (cleaned == Just "id") "param_clean_prefix strips the prefix"
    ansi <- cstr "Ada" $ \p -> takeCString =<< sqliteCoreStringUtf8ToAnsi p
    check (ansi == Just "Ada") "utf8_to_ansi copies ASCII unchanged"

    -- ---- close --------------------------------------------------------
    rClose <- sqliteCoreClose handle
    check (rClose == 1) "close"
    forM_ [db, fixture, oversize] removeIf

    checks <- readIORef checksRef
    failures <- readIORef failuresRef
    printf "\n%d checks, %d failures\n" checks failures
    exitWith (if failures > 0 then ExitFailure 1 else ExitSuccess)

-- ---- small helpers ---------------------------------------------------

removeIf :: String -> IO ()
removeIf f = do
    ok <- doesFileExist f
    when ok (removeFile f)

-- | 1024 bytes with embedded 0x00, so a C-string read would stop early.
fixtureWrite :: String -> Int -> IO ()
fixtureWrite path size =
    BS.writeFile path (BS.pack [fromIntegral (i .&. 0xFF) | i <- [0 .. size - 1]])

fixtureBytes :: String -> Int -> IO [Word8]
fixtureBytes path _size = fmap BS.unpack (BS.readFile path)
