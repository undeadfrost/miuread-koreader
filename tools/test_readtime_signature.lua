package.path="./miuread.koplugin/?.lua;"..package.path
local Protocol=require("miuread.readtime_protocol")

-- Synthetic outputs from the ARM libencrypt in WeRead E-Ink 2.1.2.
-- No account, credentials or HTTP transport are involved.
local vectors={
    {{"synthetic-token","17","1800000000","12345_device_app_book_0_+09:00_31_0"}, "28a31710fe55719fe35c409af62ffee7105eb828ec878d10a118f947e219be41"},
    {{"a","1","2","3"}, "5f866f984e2d611ccb84a3ea7372611c1b408b4c7073202cbd40a84e391aa491"},
    {{"z","9","0",""}, "acdbcf2bbe189b43348635a6d1b8cea38d2b3e4e106ee31990b68689b80ba671"},
    {{"token","999","1800000001","same_same"}, "a91c0d6c189aba6f21ce9a2dd5f01b60a28f15e25a4556fce234cfca7ded0ca7"},
    {{"token","0","1","ASCII payload"}, "a2a741741e026a75f825f0c3934894a4d72e8e9184da01e066b193803e655f71"},
}
for _,vector in ipairs(vectors) do
    local values,expected=vector[1],vector[2]
    assert(Protocol.sign(values)==expected)
end
