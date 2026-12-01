-- Native chapter packages use an account-derived AES-CBC envelope for the
-- traditional ZIP password. Keys stay in memory; no shell or password files.
local bit = require("bit")
local Codec = require("miuread.codec")
local M = {}

local decrypt_ecb,openssl_declared

local function openssl_ecb(ffi,lib)
    local new,free,init,padding,update,finish,cipher=lib.EVP_CIPHER_CTX_new,lib.EVP_CIPHER_CTX_free,
        lib.EVP_DecryptInit_ex,lib.EVP_CIPHER_CTX_set_padding,lib.EVP_DecryptUpdate,
        lib.EVP_DecryptFinal_ex,lib.EVP_aes_128_ecb
    return function(input,key)
        local ctx=new()
        if ctx==nil then return nil end
        local output=ffi.new("unsigned char[?]",#input+16)
        local length,tail=ffi.new("int[1]"),ffi.new("int[1]")
        local ok=init(ctx,cipher(),nil,key,nil)==1 and padding(ctx,0)==1
            and update(ctx,output,length,input,#input)==1
            and finish(ctx,output+length[0],tail)==1
        free(ctx)
        if ok and length[0]+tail[0]==#input then return ffi.string(output,#input) end
    end
end

function M.check_available()
    if decrypt_ecb then return true end
    local ffi=require("ffi")
    local logger=require("logger")
    local zero=string.rep("\0",16)
    local ciphertext=string.char(0x66,0xe9,0x4b,0xd4,0xef,0x8a,0x2c,0x3b,
        0x88,0x4c,0xfa,0x59,0xca,0x34,0x2b,0x2e)
    local function verify(candidate,backend)
        local ok,value=pcall(candidate,ciphertext,zero)
        if not ok or value~=zero then return false end
        decrypt_ecb=candidate
        logger.info("[MiuRead][DownloadCrypto] ready backend=",backend)
        return true
    end

    local loaded,crypto=pcall(require,"ffi/crypto")
    local issue=loaded and "wrapper_symbols" or "wrapper_load"
    if loaded and type(crypto)=="table" and type(crypto.evp_decrypt)=="function"
        and type(crypto.get_aes_ecb_cipher)=="function" then
        if verify(function(input,key)
            local output,length=crypto.evp_decrypt(crypto.get_aes_ecb_cipher(16),input,key)
            if output and tonumber(length)==#input then return ffi.string(output,length) end
        end,"koreader") then return true end
        issue="wrapper_selftest"
    end

    if not openssl_declared then
        ffi.cdef[[
        typedef struct evp_cipher_ctx_st EVP_CIPHER_CTX;
        typedef struct evp_cipher_st EVP_CIPHER;
        typedef struct engine_st ENGINE;
        EVP_CIPHER_CTX *EVP_CIPHER_CTX_new(void);
        void EVP_CIPHER_CTX_free(EVP_CIPHER_CTX *ctx);
        const EVP_CIPHER *EVP_aes_128_ecb(void);
        int EVP_DecryptInit_ex(EVP_CIPHER_CTX *, const EVP_CIPHER *, ENGINE *, const unsigned char *, const unsigned char *);
        int EVP_CIPHER_CTX_set_padding(EVP_CIPHER_CTX *, int);
        int EVP_DecryptUpdate(EVP_CIPHER_CTX *, unsigned char *, int *, const unsigned char *, int);
        int EVP_DecryptFinal_ex(EVP_CIPHER_CTX *, unsigned char *, int *);
        ]]
        openssl_declared=true
    end
    local library_loaded,symbols_found=false,false
    for _,name in ipairs({"libs/libcrypto.so.1.1","libs/libcrypto.so.3","libs/libcrypto.so.57",
        "libcrypto.so.1.1","libcrypto.so.3","crypto"}) do
        local ok,lib=pcall(ffi.load,name)
        if ok then
            library_loaded=true
            local found,candidate=pcall(openssl_ecb,ffi,lib)
            if found then
                symbols_found=true
                if verify(candidate,name) then return true end
            end
        end
    end
    local reason=symbols_found and "selftest" or (library_loaded and "symbols" or "library_load")
    logger.warn("[MiuRead][DownloadCrypto] unavailable wrapper=",issue,"openssl=",reason)
    return nil,"E-Ink 解密组件不可用（"..issue.."/"..reason.."） native_stage=decode"
end

function M.password(envelope, vid)
    vid = tostring(vid or "")
    if not vid:match("^%d+$") then error("E-Ink 账号标识无效") end
    envelope = tostring(envelope or "")
    if #envelope > 1024 or envelope == "" or envelope:find("[^%w+/=]") then
        error("E-Ink 下载密钥无效")
    end
    local input = Codec.b64decode(envelope)
    if #input == 0 or #input % 16 ~= 0 then error("E-Ink 下载密钥长度无效") end
    -- E-Ink 2.1.2 ChapterResp.aesDecryptKey repeats the UTF-8 VID bytes,
    -- then takes bytes 1..16 as key and 17..32 as IV. Its Java AES path
    -- does NOT call the phone client's nativeDecryptHeaderKey remap table.
    local material = vid:rep(math.ceil(32/#vid)):sub(1,32)
    local available,reason=M.check_available()
    if not available then error(reason,0) end
    local output=decrypt_ecb(input,material:sub(1,16))
    if not output or #output~=#input then error("E-Ink 下载密钥解码失败") end
    local plain, previous = {}, material:sub(17)
    for offset = 1, #input, 16 do
        for i = 0, 15 do plain[#plain+1] = string.char(bit.bxor(output:byte(offset+i), previous:byte(i+1))) end
        previous = input:sub(offset, offset+15)
    end
    plain = table.concat(plain)
    local padding = plain:byte(-1)
    if not padding or padding < 1 or padding > 16 or plain:sub(-padding) ~= string.rep(string.char(padding), padding) then
        error("E-Ink 下载密钥校验失败")
    end
    plain = plain:sub(1, -padding-1)
    if plain == "" then error("E-Ink 下载密钥为空") end
    return plain
end

function M.inflate(input, size)
    -- Keep allocations within the native archive parser's per-entry bound.
    size=tonumber(size)
    if not size or size<0 or size>8*1024*1024 or size~=math.floor(size)
        or type(input)~="string" or #input>32*1024*1024 then
        error("E-Ink ZIP 解压长度无效",0)
    end
    local ffi = require("ffi")
    -- Unique struct name avoids colliding with other zlib bindings in KOReader.
    if not pcall(ffi.typeof,"miuread_eink_zstream") then ffi.cdef[[
        typedef struct {
            const unsigned char *next_in; unsigned int avail_in; unsigned long total_in;
            unsigned char *next_out; unsigned int avail_out; unsigned long total_out;
            const char *msg; void *state;
            void *(*zalloc)(void *, unsigned int, unsigned int);
            void (*zfree)(void *, void *); void *opaque;
            int data_type; unsigned long adler; unsigned long reserved;
        } miuread_eink_zstream;
        const char *zlibVersion(void);
        int inflateInit2_(void *, int, const char *, int);
        int inflate(void *, int);
        int inflateEnd(void *);
    ]] end
    -- Keep declarations once even when many chapter entries are decompressed.
    local inflate_impl
    -- LuaJIT FFI provides ffi.load(), not ffi.loadlib().  A few KOReader
    -- platforms expose libz under a different SONAME.
    local loaded,lib
    for _,name in ipairs({"z","libz.so.1","libz.so","zlib1"}) do
        loaded,lib=pcall(ffi.load,name)
        if loaded then break end
    end
    if not loaded then error("E-Ink 解压组件不可用",0) end
    inflate_impl = function(data, expected)
        -- The cached implementation must validate every later entry too.
        expected=tonumber(expected)
        if not expected or expected<0 or expected>8*1024*1024
            or expected~=math.floor(expected) or type(data)~="string"
            or #data>32*1024*1024 then
            error("E-Ink ZIP 解压长度无效",0)
        end
        local stream = ffi.new("miuread_eink_zstream[1]")
        local buffer = ffi.new("unsigned char[?]", math.max(1, expected))
        stream[0].next_in = data; stream[0].avail_in = #data
        stream[0].next_out = buffer; stream[0].avail_out = math.max(1, expected)
        -- Cast to void* so LuaJIT accepts the struct even when KOReader's
        -- ffi/zlib has already bound inflateInit2_/inflate/inflateEnd to z_stream*.
        local stream_ptr = ffi.cast("void *", stream)
        if lib.inflateInit2_(stream_ptr, -15, lib.zlibVersion(), ffi.sizeof(stream[0])) ~= 0 then error("E-Ink ZIP 解压初始化失败") end
        local status = lib.inflate(stream_ptr, 4)
        local actual, consumed = tonumber(stream[0].total_out), tonumber(stream[0].total_in)
        lib.inflateEnd(stream_ptr)
        if status ~= 1 or actual ~= expected or consumed ~= #data then error("E-Ink ZIP 解压校验失败") end
        return ffi.string(buffer, actual)
    end
    M.inflate = inflate_impl
    return inflate_impl(input, size)
end

return M
