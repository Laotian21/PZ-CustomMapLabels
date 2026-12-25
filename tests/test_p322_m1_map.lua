if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path end
UIFont={Small="Small",Medium="Medium",SdfBold="Bold",SdfBoldItalic="Italic"}
local Fonts=require("CML_CanvasFonts")
local R=require("CML_LabelRenderer")
local function near(a,b) assert(math.abs(a-b)<.0001,tostring(a).." != "..tostring(b)) end
local fit=Fonts.fit
local lastContext,lastFont,fits
function Fonts.fit(adapter,slot,font,context,text)
    lastContext,lastFont,fits=context,font,(fits or 0)+1
    return fit(adapter,slot,font,context,text)
end
local time
function getTimestampMs() return time or 0 end
local tex={}
function tex:isReady() return true end
function tex:getWidth() return 2048 end
function tex:getHeight() return 2048 end
function tex:split() return self end
function getTexture() return tex end
local api={zoom=12,scale=1}
function api:getStyleAPI() return self end
function api:getLayerByName() return self end
function api:getFont() return self.font end
function api:getFillStops() return 1 end
function api:getFillZoom() return 0 end
function api:getFillRed() return 0 end
function api:getFillGreen() return 0 end
function api:getFillBlue() return 0 end
function api:getFillAlpha() return 255 end
function api:getSymbolsAPIv2() return self end
function api:getTextLayoutWidth() return 100 end
function api:getTextLayoutHeight() return 32 end
function api:getDisplayScale() return self.scale end
function api:getZoomF() return self.zoom end
function api:getWorldScale() return 1 end
function api:worldToUIX(x,y) return x end
function api:worldToUIY(x,y) return self.iso and y*.5 or y end
local ui={width=500,height=500,mapAPI=api,javaObject={}}
local left,top,right,bottom
local function point(x,y)
    left,top=math.min(left,x),math.min(top,y)
    right,bottom=math.max(right,x),math.max(bottom,y)
end
function ui:drawSubTexture(texture,sx,sy,sw,sh,x,y,w,h)
    point(x,y);point(x+w,y+h)
end
function ui.javaObject:DrawPolygon(tile,x,y,a,b,c,d,e,f)
    point(x,y);point(a,b);point(c,d);point(e,f)
end
local function render(records)
    left,top,right,bottom=math.huge,math.huge,-math.huge,-math.huge
    assert(R.render(ui,records,false,true)==1)
    local l,t,r,b=R.bounds(records[1],ui._cmlForcedLabelFrame)
    near(l,left);near(t,top);near(r,right);near(b,bottom)
end
local function check(rec,slot,context)
    local row=rec.rows[1]
    local s,inset=fit(rec.adapter,slot,api.font,context,row.text)
    assert(lastContext==context and lastFont==api.font)
    near(row.height,slot);near(row.scale,s);near(row.width,row.run.advance*s)
    near(row.y,-slot*.75);near(row.x,-row.width*.25)
    near(row.dx,rec.ux*row.x+rec.vx*(row.y+inset))
    near(row.dy,rec.uy*row.x+rec.vy*(row.y+inset))
end
for _,font in ipairs({UIFont.Medium,UIFont.SdfBold,UIFont.SdfBoldItalic}) do
    local context=font==UIFont.Medium and "map" or "sdf"
    api.font,api.iso,api.zoom,api.scale=font,false,12,1
    ui._cmlForcedLabelFrame=nil
    local ctx={api=api,ui=ui,symbols=api,forceModern=true,note=true,layers={},mapFont="ink"}
    local p={x=210,y=180,scale=3,anchorX=.25,anchorY=.75,rotation=0,matchPerspective=true,layerID="private"}
    local rec=assert(R.prepare(p,"West",nil,ctx))
    check(rec,24,context)
    local records={rec}
    render(records);check(rec,32,context)
    api.zoom,api.scale=14,1.5
    render(records);check(rec,48,context)
    assert(ui._cmlForcedLabelFrame.directions==4)
    api.iso=true
    local before=fits
    render(records);check(rec,48,context)
    assert(fits==before,"a new camera basis should reuse the fitted line")
    time=(time or 0)+150
    render(records)
    assert(ui._cmlForcedLabelFrame.directions==8 and fits==before)
    assert(rec.ground and p.scale==3 and p.x==210 and p.y==180 and p.fontId==nil)
    assert(p.anchorX==.25 and p.anchorY==.75 and p.rotation==0 and p.matchPerspective)
end
print("PASS map font slots, initial fit, zoom, tilt, flat ink, halo bounds and source preservation")
