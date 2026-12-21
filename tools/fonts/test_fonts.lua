local data = require "generated/CML_CanvasFontsData"
local function hex(s,a,b) return tonumber(string.sub(s,a,b),16) end
for _,id in ipairs({'reed','rice','slate','ink'}) do
    local item = data[id]
    assert(item.id == id and item.version == 1 and item.pages == 2)
    local ranges, n, last = item.ranges, 0, -1
    assert(#ranges % 8 == 0)
    for j=1,#ranges,8 do
        local first,final = hex(ranges,j,j+3),hex(ranges,j+4,j+7)
        assert(first>last and final>=first and final<=65535)
        if id=='ink' then
            for cp=first,final do
                local pos = (n+cp-first)*21+1
                assert(hex(item.metrics,pos,pos+3)==cp)
                assert(hex(item.metrics,pos+4,pos+4)<=1)
                assert(hex(item.metrics,pos+19,pos+20)>0)
            end
        end
        n=n+final-first+1
        last=final
    end
    assert(n==item.count)
    print('PASS '..id..' count='..n..' ranges='..(#ranges/8))
end
assert(#data.ink.metrics==data.ink.count*21)
