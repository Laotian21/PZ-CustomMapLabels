-- B42.23's CN bitmap fonts omit some simplified glyphs. Only substitute
-- for display after proving the active font lacks the original and can
-- draw the alternative. Never change translations, map data or input text.
local Glyph={}
local Fonts=require("CML_CanvasFonts")
-- BMP codepoint pairs for CML translations, map names and common note terms.
local alternatives={
    [20020]=33256,[20026]=28858,[20048]=27138,[20052]=21932,[20065]=37129,[20070]=26360,
    [20081]=20098,[20165]=20677,[20179]=20489,[20260]=20663,[20262]=20523,[20391]=20596,
    [20542]=20670,[20648]=20786,[20848]=34349,[20851]=38364,[20859]=39178,[20869]=20839,
    [20876]=20874,[20889]=23531,[20891]=36557,[20987]=25802,[21017]=21063,[21019]=21109,
    [21035]=21029,[21150]=36774,[21171]=21214,[21306]=21312,[21333]=21934,[21381]=24307,
    [21439]=32291,[22260]=22285,[22270]=22294,[22278]=22291,[22330]=22580,[23045]=23149,
    [23467]=23470,[23485]=23532,[23486]=36051,[23545]=23565,[23548]=23566,[23558]=23559,
    [23618]=23652,[23707]=23798,[24102]=24118,[24211]=24235,[24212]=25033,[24223]=24290,
    [24320]=38283,[24323]=26820,[24352]=24373,[24377]=24392,[24402]=27512,[24403]=30070,
    [24405]=37636,[24452]=24465,[24577]=24907,[24748]=25080,[25103]=25138,[25112]=25136,
    [25191]=22519,[25193]=25844,[25195]=25475,[25250]=25654,[25253]=22577,[25318]=25876,
    [25321]=25799,[25439]=25613,[25442]=25563,[25968]=25976,[26029]=26039,[26087]=33290,
    [26102]=26178,[26174]=39023,[26242]=26283,[26415]=34899,[26434]=38620,[26469]=20358,
    [26472]=26954,[26538]=27085,[26539]=26963,[26631]=27161,[26639]=27396,[26641]=27193,
    [26723]=27284,[26816]=27298,[26925]=27234,[27004]=27155,[27178]=27243,[27431]=27472,
    [27809]=27794,[27814]=28138,[27973]=28154,[27979]=28204,[28291]=28528,[28388]=28670,
    [28909]=29105,[29233]=24859,[29366]=29376,[29420]=29544,[29425]=29508,[29549]=29562,
    [29616]=29694,[30103]=30274,[30417]=30435,[30424]=30436,[30721]=30908,[30784]=30990,
    [31216]=31281,[31579]=31721,[31614]=31805,[31616]=31777,[32039]=32202,[32418]=32005,
    [32423]=32026,[32431]=32020,[32435]=32013,[32437]=32305,[32440]=32025,[32441]=32011,
    [32447]=32218,[32452]=32068,[32454]=32048,[32456]=32066,[32465]=32129,[32467]=32080,
    [32472]=32362,[32487]=32380,[32490]=32210,[32493]=32396,[32500]=32173,[32508]=32156,
    [32511]=32160,[32512]=32180,[32534]=32232,[32553]=32302,[32599]=32645,[32932]=33178,
    [33640]=34113,[33713]=33802,[33829]=29151,[33832]=34217,[34394]=34395,[35266]=35264,
    [35268]=35215,[35272]=35261,[35745]=35336,[35748]=35469,[35753]=35731,[35758]=35696,
    [35759]=35338,[35760]=35352,[35768]=35377,[35775]=35370,[35777]=35657,[35782]=35672,
    [35786]=35386,[35793]=35695,[35797]=35430,[35805]=35441,[35813]=35442,[35814]=35443,
    [35821]=35486,[35823]=35492,[35828]=35498,[35831]=35531,[35834]=35582,[35835]=35712,
    [35843]=35519,[35879]=35600,[36133]=25943,[36136]=36074,[36141]=36092,[36148]=36028,
    [36153]=36027,[36164]=36039,[36182]=36084,[36187]=36093,[36716]=36681,[36731]=36629,
    [36733]=36617,[36739]=36611,[36742]=36635,[36752]=36667,[36753]=36655,[36807]=36942,
    [36824]=36996,[36825]=36889,[36827]=36914,[36828]=36960,[36830]=36899,[36873]=36984,
    [36874]=36956,[36923]=37007,[38024]=37341,[38025]=37336,[38051]=37393,[38062]=37397,
    [38085]=37467,[38142]=37832,[38144]=37559,[38145]=37782,[38170]=37672,[38190]=37749,
    [38381]=38281,[38382]=21839,[38405]=38321,[38504]=38549,[38544]=38577,[38590]=38627,
    [38607]=38619,[38745]=38748,[39030]=38914,[39033]=38917,[39034]=38918,[39035]=38920,
    [39039]=38931,[39044]=38928,[39064]=38988,[39068]=38991,[39302]=39208,[39545]=39378,
    [39564]=39511,[40065]=39791,[40486]=40201,
    [8211]="-",[8220]='"',[8221]='"',[8230]="...",[8594]="->"
}
local utf16=pcall(string.char,256)
local function character(n)
    if type(n)=="string" then return n end
    if utf16 then return string.char(n) end
    return string.char(224+math.floor(n/4096),128+math.floor(n/64)%64,128+n%64)
end
local lookup={}
for cp,target in pairs(alternatives) do lookup[character(cp)]=character(target) end
local fonts={}
local lastEnvironment
local function resolve(tm,font,original,fallback)
    local width=tm:MeasureStringX(font,original)
    if width==0 and tm:MeasureStringX(font,fallback)>0 then return fallback end
    return original
end
function Glyph.display(text,font,uiKey)
    if not font or type(text)~="string" or not text:find("[^ -~]") or not getTextManager then return text end
    local tm=getTextManager()
    if not tm or not tm.MeasureStringX then return text end
    local environment=Fonts.environmentRevision()
    if lastEnvironment~=environment then fonts={};lastEnvironment=environment end
    local cache=fonts[font]
    if not cache or cache.tm~=tm then
        cache={tm=tm,chars={},strings={}}
        fonts[font]=cache
    end
    -- At most the last rendering per translation key. User notes are never cached here.
    local old=uiKey and cache.strings[uiKey]
    if old and old.input==text then return old.output end
    local i,start,parts=1,1,nil
    while i<=#text do
        local b=text:byte(i)
        local step=1
        if not utf16 and b>=192 then step=b>=240 and 4 or (b>=224 and 3 or 2) end
        if b>127 then
            local ch=text:sub(i,i+step-1)
            local fallback=lookup[ch]
            if fallback then
                local target=cache.chars[ch]
                if not target then
                    local ok,result=pcall(resolve,tm,font,ch,fallback)
                    if not ok then return text end
                    cache.chars[ch]=result;target=result
                end
                if target~=ch then
                    parts=parts or {}
                    parts[#parts+1]=text:sub(start,i-1)
                    parts[#parts+1]=target
                    start=i+step
                end
            end
        end
        i=i+step
    end
    local result=text
    if parts then parts[#parts+1]=text:sub(start);result=table.concat(parts) end
    if uiKey then cache.strings[uiKey]={input=text,output=result} end
    return result
end
function Glyph.translate(key,...)
    local text=getText(key,...)
    if type(key)~="string" or key:sub(1,7)~="UI_CML_" then return text end
    return Glyph.display(text,UIFont and UIFont.Small,key)
end
return Glyph
