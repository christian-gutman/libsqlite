{-# LANGUAGE ForeignFunctionInterface #-}

-- | libsqlite3 binding for Haskell. Complete frozen API: 35 symbols.
--
-- GHC's FFI maps C declarations directly, including the union inside
-- sqlite_core_param_t, so this module declares the API rather than wrapping
-- it: the parameter struct, the union and the callback type are the C ones,
-- with no reinterpretation of bytes.
--
-- Naming follows the repo convention: the C symbol name, lower-cased where
-- the C header used a capital (see bindings/CONTRACT.md §3).
--
-- Build: ghc -O2 ExampleFull.hs LibSqlite.hs -L<dir> -lsqlite3
-- Run:   LD_LIBRARY_PATH=<dir> ./examplefull

module LibSqlite
    ( -- * handles
      Sqlite3
    , Sqlite3Stmt
    , Param(..)
    , Value(..)
    , ParamType(..)
    , Direction(..)
    , RowCallbackFn
    -- * constants
    , sqliteOk
    , sqliteMisuse
    , sqliteCantopen
    , typeNull, typeInt, typeDouble, typeText, typeBlob
    , directionInput, directionOutput
    , blobTooSmall
    -- * the frozen surface, grouped as in sqlite.def
    , sqliteCoreVersion
    , sqliteCoreSqliteVersion
    , sqliteCoreErrorCode
    , sqliteCoreErrorCodeExtended
    , sqliteCoreErrorMessage
    , sqliteCoreStringFormat
    , sqliteCoreStringConcat
    , sqliteCoreStringFree
    , sqliteCoreStringUtf8ToAnsi
    , sqliteCoreStringAnsiToUtf8
    , sqliteCoreOpen
    , sqliteCoreOpenEx
    , sqliteCoreOpenReadonly
    , sqliteCoreOpenOrCreate
    , sqliteCoreOpenUriReadonly
    , sqliteCoreClose
    , sqliteCoreIsReadonly
    , sqliteCoreLastInsertRowid
    , sqliteCoreSetBusyTimeout
    , sqliteCoreParamCleanPrefix
    , sqliteCoreExecuteCommand
    , sqliteCoreExecuteTransaction
    , sqliteCoreExecuteNonQuery
    , sqliteCoreExecuteScalar
    , sqliteCoreExecuteReader
    , sqliteCoreBeginTransaction
    , sqliteCoreCommitTransaction
    , sqliteCoreRollbackTransaction
    , sqliteCoreJsonWriterCallback
    , sqliteCoreExecuteReaderToJson
    , sqliteCoreInsertJson
    , sqliteCoreUpdateJson
    , sqliteCoreGetBlob
    , sqliteCoreInsertBlob
    , sqliteCoreUpdateBlob
    -- * helpers (Haskell side; none of these touch the library)
    , mkRowCallback
    , takeCString
    , peekMaybe
    , withErrBuf
    , errText
    , cstr
    , withParams
    ) where

import Data.Int (Int64)
import Foreign.C.String (CString, peekCString, withCString)
import Foreign.C.Types
import Foreign.Marshal.Alloc (allocaBytes)
import Foreign.Marshal.Array (withArrayLen)
-- FunPtr is listed explicitly: this import has a restricting list, and an
-- explicit list is the one place Haskell will not find a type you forgot.
import Foreign.Ptr (Ptr, FunPtr, nullPtr)
import Foreign.Storable (Storable(..), pokeByteOff, peekByteOff)

-- | Opaque, as in the C header.
data Sqlite3
data Sqlite3Stmt

-- | sqlite_core_param_type_t
data ParamType = TypeNull | TypeInt | TypeDouble | TypeText | TypeBlob
  deriving (Eq, Show)

typeNull, typeInt, typeDouble, typeText, typeBlob :: CInt
typeNull = 0
typeInt = 2
typeDouble = 4
typeText = 6
typeBlob = 8

-- | sqlite_core_param_direction_t
data Direction = DirectionInput | DirectionOutput
  deriving (Eq, Show)

directionInput, directionOutput :: CInt
directionInput = 1
directionOutput = 2

sqliteOk, sqliteMisuse, sqliteCantopen :: CInt
sqliteOk = 0
sqliteMisuse = 21
sqliteCantopen = 14

blobTooSmall :: CInt
blobTooSmall = -3

-- | The union inside sqlite_core_param_t. Which member is live is exactly
-- what Param.type says after a call, and that is the rule 'peek' uses when it
-- reads one back: this is why execute_scalar is a plain call here and not a
-- reinterpretation of bytes.
data Value
    = VDouble CDouble
    | VInt Int64
    | VBlob (Ptr CChar) CInt CInt
      -- ^ ptr, len, max_len - the destination buffer the caller pre-allocates
    deriving (Show, Eq)

-- | Mirror of sqlite_core_param_t: 40 bytes, 8-byte aligned, the union at
-- offset 24.
data Param = Param
    { pName :: CString
    , pNoInsensitive :: CInt
    , pType :: CInt
    , pDirection :: CInt
    , pValue :: Value
    } deriving (Show)

instance Storable Param where
    sizeOf _ = 40
    alignment _ = 8
    peek p = do
        nm <- peekByteOff p 0
        nins <- peekByteOff p 8
        ty <- peekByteOff p 12
        dir <- peekByteOff p 16
        v <- if ty == typeInt
                 then VInt <$> peekByteOff p 24
                 else if ty == typeDouble
                     then VDouble <$> peekByteOff p 24
                     else do
                         ptr <- peekByteOff p 24
                         len <- peekByteOff p 32
                         mx <- peekByteOff p 36
                         return (VBlob ptr len mx)
        return (Param nm nins ty dir v)
    poke p (Param nm nins ty dir v) = do
        pokeByteOff p 0 nm
        pokeByteOff p 8 nins
        pokeByteOff p 12 ty
        pokeByteOff p 16 dir
        case v of
            VDouble d -> pokeByteOff p 24 d
            VInt i -> pokeByteOff p 24 i
            VBlob ptr len mx -> do
                pokeByteOff p 24 ptr
                pokeByteOff p 32 len
                pokeByteOff p 36 mx

-- | The callback type: (sqlite3_stmt *, int, int, void *) -> int
type RowCallbackFn = Ptr Sqlite3Stmt -> CInt -> CInt -> Ptr () -> IO CInt

-- ---- the frozen surface -----------------------------------------------

foreign import ccall unsafe "sqlite_core_version"
    sqliteCoreVersion :: IO CString
foreign import ccall unsafe "sqlite_core_sqlite_version"
    sqliteCoreSqliteVersion :: IO CString

foreign import ccall unsafe "sqlite_core_error_code"
    sqliteCoreErrorCode :: Ptr Sqlite3 -> IO CInt
foreign import ccall unsafe "sqlite_core_error_code_extended"
    sqliteCoreErrorCodeExtended :: Ptr Sqlite3 -> IO CInt
foreign import ccall unsafe "sqlite_core_error_message"
    sqliteCoreErrorMessage :: Ptr Sqlite3 -> IO CString

-- | Variadic in C. GHC cannot build a C va_list, so this import gives it a
-- fixed three-argument signature (format, one int, one string). Every
-- combination the example needs fits, and anything else is not reachable
-- from Haskell - see the note in the README.
foreign import ccall unsafe "sqlite_core_string_format"
    sqliteCoreStringFormat :: CString -> CInt -> CString -> IO CString
foreign import ccall unsafe "sqlite_core_string_concat"
    sqliteCoreStringConcat :: CString -> CString -> IO CString
foreign import ccall unsafe "sqlite_core_string_free"
    sqliteCoreStringFree :: CString -> IO ()
foreign import ccall unsafe "sqlite_core_string_utf8_to_ansi"
    sqliteCoreStringUtf8ToAnsi :: CString -> IO CString
foreign import ccall unsafe "sqlite_core_string_ansi_to_utf8"
    sqliteCoreStringAnsiToUtf8 :: CString -> IO CString

foreign import ccall unsafe "sqlite_core_open"
    sqliteCoreOpen :: CString -> Ptr CInt -> IO (Ptr Sqlite3)
foreign import ccall unsafe "sqlite_core_open_ex"
    sqliteCoreOpenEx :: CString -> CInt -> Ptr CInt -> IO (Ptr Sqlite3)
foreign import ccall unsafe "sqlite_core_open_readonly"
    sqliteCoreOpenReadonly :: CString -> Ptr CInt -> IO (Ptr Sqlite3)
foreign import ccall unsafe "sqlite_core_open_or_create"
    sqliteCoreOpenOrCreate :: CString -> Ptr CInt -> IO (Ptr Sqlite3)
foreign import ccall unsafe "sqlite_core_open_uri_readonly"
    sqliteCoreOpenUriReadonly :: CString -> Ptr CInt -> IO (Ptr Sqlite3)
foreign import ccall unsafe "sqlite_core_close"
    sqliteCoreClose :: Ptr Sqlite3 -> IO CInt
foreign import ccall unsafe "sqlite_core_is_readonly"
    sqliteCoreIsReadonly :: Ptr Sqlite3 -> IO CInt
foreign import ccall unsafe "sqlite_core_last_insert_rowid"
    sqliteCoreLastInsertRowid :: Ptr Sqlite3 -> IO Int64
foreign import ccall unsafe "sqlite_core_set_busy_timeout"
    sqliteCoreSetBusyTimeout :: Ptr Sqlite3 -> CInt -> IO CInt

foreign import ccall unsafe "sqlite_core_param_clean_prefix"
    sqliteCoreParamCleanPrefix :: CString -> IO CString

foreign import ccall unsafe "sqlite_core_execute_command"
    sqliteCoreExecuteCommand :: Ptr Sqlite3 -> CString -> Ptr CChar -> CInt
                            -> IO CInt
foreign import ccall unsafe "sqlite_core_execute_transaction"
    sqliteCoreExecuteTransaction :: Ptr Sqlite3 -> CString -> CInt -> Ptr CChar
                                 -> CInt -> IO CInt
foreign import ccall unsafe "sqlite_core_execute_non_query"
    sqliteCoreExecuteNonQuery :: Ptr Sqlite3 -> CString -> Ptr Param -> CInt
                              -> Ptr CChar -> CInt -> IO CInt
foreign import ccall unsafe "sqlite_core_execute_scalar"
    sqliteCoreExecuteScalar :: Ptr Sqlite3 -> CString -> Ptr Param -> CInt
                            -> Ptr Param -> Ptr CChar -> CInt -> IO CInt
-- | `safe`, not `unsafe`: this is the one function in the frozen surface
-- that calls *back* into Haskell, and an `unsafe` import that re-enters the
-- runtime aborts the process with "schedule: re-entered unsafely". The
-- difference costs a run-time lock on this call and nothing else.
foreign import ccall safe "sqlite_core_execute_reader"
    sqliteCoreExecuteReader :: Ptr Sqlite3 -> CString -> Ptr Param -> CInt
                            -> FunPtr RowCallbackFn -> Ptr () -> Ptr CChar
                            -> CInt -> IO CInt

foreign import ccall unsafe "sqlite_core_begin_transaction"
    sqliteCoreBeginTransaction :: Ptr Sqlite3 -> Ptr CChar -> CInt -> IO CInt
foreign import ccall unsafe "sqlite_core_commit_transaction"
    sqliteCoreCommitTransaction :: Ptr Sqlite3 -> Ptr CChar -> CInt -> IO CInt
foreign import ccall unsafe "sqlite_core_rollback_transaction"
    sqliteCoreRollbackTransaction :: Ptr Sqlite3 -> Ptr CChar -> CInt -> IO CInt

foreign import ccall unsafe "sqlite_core_json_writer_callback"
    sqliteCoreJsonWriterCallback :: Ptr Sqlite3Stmt -> CInt -> CInt -> Ptr ()
                                 -> IO CInt
foreign import ccall unsafe "sqlite_core_execute_reader_to_json"
    sqliteCoreExecuteReaderToJson :: Ptr Sqlite3 -> CString -> Ptr Param -> CInt
                                  -> Ptr CString -> Ptr CChar -> CInt -> IO CInt
foreign import ccall unsafe "sqlite_core_insert_json"
    sqliteCoreInsertJson :: Ptr Sqlite3 -> CString -> CString -> Ptr CChar
                         -> CInt -> IO CInt
foreign import ccall unsafe "sqlite_core_update_json"
    sqliteCoreUpdateJson :: Ptr Sqlite3 -> CString -> CString -> CString
                         -> Ptr CChar -> CInt -> IO CInt

foreign import ccall unsafe "sqlite_core_get_blob"
    sqliteCoreGetBlob :: Ptr Sqlite3 -> CString -> Ptr () -> CInt
                      -> Ptr CInt -> IO CInt
foreign import ccall unsafe "sqlite_core_insert_blob"
    sqliteCoreInsertBlob :: Ptr Sqlite3 -> CString -> CString -> Int64
                         -> CString -> CInt -> Ptr CInt -> Ptr CChar -> CInt
                         -> IO CInt
foreign import ccall unsafe "sqlite_core_update_blob"
    sqliteCoreUpdateBlob :: Ptr Sqlite3 -> CString -> CString -> Int64
                         -> CString -> CInt -> Ptr CInt -> Ptr CChar -> CInt
                         -> IO CInt

-- | Turns a Haskell function into the C function pointer the reader needs.
-- The FunPtr has to stay referenced for as long as the library may call it,
-- which the caller arranges by holding it across the call. Also `safe`, for
-- the same reason as the reader above.
foreign import ccall safe "wrapper"
    mkRowCallback :: RowCallbackFn -> IO (FunPtr RowCallbackFn)

-- ---- helpers ----------------------------------------------------------

-- | Reads a library-owned heap string and frees it.
takeCString :: CString -> IO (Maybe String)
takeCString p
    | p == nullPtr = return Nothing
    | otherwise = do
        s <- peekCString p
        sqliteCoreStringFree p
        return (Just s)

-- | Reads a static library string; never freed. CString is maybe a NULL, so
-- this reports it the Haskell way.
peekMaybe :: CString -> IO (Maybe String)
peekMaybe p
    | p == nullPtr = return Nothing
    | otherwise = fmap Just (peekCString p)

-- | The error buffer: one per call, because the API never keeps the pointer.
withErrBuf :: Int -> (Ptr CChar -> CInt -> IO a) -> IO a
withErrBuf size f = allocaBytes size (\p -> f p (fromIntegral size))

errText :: Ptr CChar -> IO String
errText = peekCString

-- | A NUL-terminated copy that stays alive: withCString pins the Haskell
-- string for the duration of the action, so the library may read it while
-- the action runs and not after it - the same rule as everywhere else here.
cstr :: String -> (CString -> IO a) -> IO a
cstr = withCString

-- | Pokes an array of parameters and runs an action with the pointer, so the
-- Haskell-side allocations stay alive for the whole call.
withParams :: [Param] -> (Ptr Param -> CInt -> IO a) -> IO a
withParams [] f = f nullPtr 0
withParams ps f = withArrayLen ps (\n p -> f p (fromIntegral n))