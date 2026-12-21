-- Board geometry is already in world squares. Only decoration sizes need
-- this conversion. B42 exposes the *displayed* (smooth) scale, including
-- the map viewport height. A zoom level by itself is not a pixel scale.
local Scale={MIN=1e-7,MAX=100000}
local function read(api) return api:getWorldScale() end
function Scale.current(ui)
    local api=ui and ui.mapAPI
    if api and api.getWorldScale then
        local ok,n=pcall(read,api)
        if ok and type(n)=="number" and n>=Scale.MIN and n<=Scale.MAX then return n end
    end
end
function Scale.factor(style,current)
    if not current or (style and style.fixedSize) then return 1 end
    -- Old boards never stored a creation camera. Use one pixel per square
    -- as their permanent baseline, independent of who opens the map first.
    local ref=style and style.referenceScale or 1
    -- Bound pathological imported ratios before passing them to Java.
    if type(ref)~="number" or not (ref>=Scale.MIN and ref<=Scale.MAX) then return 1 end
    return math.min(current/ref,65536)
end
return Scale
