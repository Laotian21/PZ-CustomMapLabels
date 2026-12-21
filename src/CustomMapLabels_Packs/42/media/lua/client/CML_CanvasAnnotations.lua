-- Number markers and callouts are single editable notes. Keep both anchors
-- in world space so clipping, export, undo and import all see one object.
local Model=require("CML_CanvasModel")
local A={}

function A.tool(v)
    if v.numbered then return "number" end
    if v.leader then return "callout" end
    return v.kind
end

-- Only called on placement, never while rendering or moving the pointer.
function A.nextNumber(doc)
    local n=0
    for _,v in ipairs(doc.items) do
        if v.numbered then n=math.max(n,tonumber(v.text) or 0) end
    end
    if n<999999 then return tostring(n+1) end
end

function A.number(doc,p,layer,style)
    local text=A.nextNumber(doc)
    if not text then return nil,"number limit" end
    local s=Model.clone(style or {})
    s.align=s.align or "center"
    return {kind="note",text=text,numbered=true,x=p.x,y=p.y,layerId=layer,style=s}
end

function A.callout(tip,body,layer,style)
    return {kind="note",text="",x=body.x,y=body.y,leader={x=tip.x,y=tip.y},
        layerId=layer,style=Model.clone(style or {})}
end

-- Intersect the ray from the centre to the target with the actual laid-out
-- note, including line wrapping and padding. Never run a line through text.
function A.connector(box,x,y)
    local cx,cy=(box.x1+box.x2)*.5,(box.y1+box.y2)*.5
    local dx,dy=x-cx,y-cy
    local t=1
    if dx~=0 then t=math.min(t,(box.x2-cx)/math.abs(dx)) end
    if dy~=0 then t=math.min(t,(box.y2-cy)/math.abs(dy)) end
    if t>=1 then return end
    return {x=cx+dx*t,y=cy+dy*t},{x=x,y=y}
end

return A
