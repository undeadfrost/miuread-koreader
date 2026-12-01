-- Protocol byte data and behavior verified against WeRead E-Ink 2.1.2 ARM libencrypt.
local sha256=require("miuread.digests").sha256
local xor_byte=require("bit").bxor
local alphabet_hex="34ca55401db693c63130293532a7b811c2b516fa8bb124a4109004e908f83b8a"
    .."9c8c44f9bc5c69e2a1dad2d37589f71e2d5056d77253bf22fb200f012e45876e"
    .."6648f2e0cdfe67a943f49451cea54aee13268eccaa33145d0e39bbcf912b814d"
    .."ea99ec1a2c85c5d936744b18e1f13d9d419fb4170dd64cbedcaf972877f062ff"
    .."71c1c8278f6c68a89be6591c1b1209984e3f063700ba1f0a192fc9d5d057496f"
    .."fd25e4610c42cb96645fdbad60238d9a6dc3c45e3eb9926abd5b077f7695ed4f"
    .."ab847a80e778c7e5eb73836bfc38467d4765b352633a05d1efa3a6de9e3c02ae"
    .."b27ba0f6f32ac0ac86035a540bf582d47ee3dfb0d8dd21e87c88a2795870b715"
local byte_hex={}
for index=1,#alphabet_hex,2 do
    byte_hex[(index-1)/2]=alphabet_hex:sub(index,index+1)
end

local function decode_byte(pair)
    return string.char(tonumber(pair,16))
end

local function digest_rotated(message)
    local checksum=0
    for index=1,#message do checksum=xor_byte(checksum,message:byte(index)) end
    local count=(checksum%11)%#message
    if count==0 then return sha256(message) end
    local split=#message-count
    return sha256(message:sub(split+1)..message:sub(1,split))
end

local function sign(fields)
    -- Encoding each byte with two digits makes the sort an unsigned byte sort,
    -- including when a mapped argument contains a zero byte.
    local encoded={"3561366631"}
    for index,value in ipairs(fields) do
        local argument=tostring(value)
        local bytes={}
        for offset=1,#argument do bytes[offset]=byte_hex[argument:byte(offset)] end
        encoded[index+1]=table.concat(bytes)
    end
    table.sort(encoded)
    local wire=table.concat(encoded):gsub("..",decode_byte)
    return digest_rotated(digest_rotated(wire))
end

return {sign=sign}
