local Glyph=require("CML_GlyphFallback")
-- Only Engine changes native visibility. No Java symbol handles survive prepare().
local Theme=require("CML_Theme")
local ThemeData=require("CML_ThemeData")
local Text=require("CML_TextLayout")
local Layout=require("CML_LabelLayout")
local Locale=require("CML_Locale")
local Registry=require("CML_Registry")
local Fonts=require("CML_CanvasFonts")
local Project=require("CML_ProjectedFonts")
local Renderer={}
local groups={['text-town']='Town',['text-place']='POI',['text-building']='Building',
    ['text-forest']='Forest',['text-street']='Street',['text-water']='Water',
    ['text-water-nofade']='Water',['text-water-medium']='Water',['text-water-small']='Water'}
local offsets={{-.707,-.707},{-.707,.707},{.707,-.707},{.707,.707},{-1,0},{1,0},{0,-1},{0,1}}
local subInk={r=.15,g=.13,b=.11}
local modern=ThemeData.bigLabelStyles.modern_halo
local shadowAlpha=.32
local function haloStyle(style) return not style or style.id==nil or style.id=="modern_halo" end
-- Each sync gets a fresh context. Decode at most two palettes, never per frame.
local function sourceStyle(style,source)
    local id=style.splitModAndVanilla~=false and source=="mod" and "mod" or "vanilla"
    local profile=(style.sourceProfiles and style.sourceProfiles[id]) or ThemeData.defaultProfiles[id]
    local scales=modern.haloThicknessScale
    return {follow=profile.followMapColor,text=ThemeData.color(profile.textColor),
        halo=ThemeData.color(profile.haloColor,id=="mod" and .94 or .92),
        thickness=haloStyle(style) and (scales[style.haloThicknessPreset] or scales.standard) or 0}
end
function Renderer.resolveStyle(style,source,ink,explicitInk,cache)
    local id=source=="mod" and "mod" or "vanilla"
    local track=cache and cache[id]
    if not track then
        track=sourceStyle(style or modern,id)
        if cache then cache[id]=track end
    end
    local follow=track.follow and not explicitInk
    return (explicitInk or follow) and ink or track.text,track.halo,track.thickness,follow
end
function Renderer.available(ui,force)
    if ui and ui._cmlNoGround and ui._cmlFailedMapWidget~=ui.javaObject then
        ui._cmlNoGround,ui._cmlFailedMapWidget,ui._cmlLabelFrame=nil,nil,nil
    end
    local api=ui and ui.mapAPI
    return api and not ui._cmlOverlayFailed and type(ui.prerender)=="function"
        and type(ui.drawTextZoomed)=="function" and type(api.worldToUIX)=="function"
        and type(api.worldToUIY)=="function" and type(api.getZoomF)=="function"
        and UIFont and UIFont.Medium and (force or ((Theme.getBigLabelDisplayStyle and Theme.getBigLabelDisplayStyle()) or Theme.getBigLabelStyle()).id~="vanilla_print")
end

-- Read each native layer once per sync, including skin replacements and the
-- map-local no-fade copies. Unknown or unreadable layers stay native.
local function stops(ctx,id)
    if ctx.layers[id]~=nil then return ctx.layers[id] end
    ctx.layers[id]=false
    local layer=ctx.api:getStyleAPI():getLayerByName(id)
    if not layer then return end
    local list={}
    for i=0,layer:getFillStops()-1 do
        local z=layer:getFillZoom(i)
        if i>0 and z<=list[i].z then return end
        list[i+1]={z=z,r=layer:getFillRed(i)/255,g=layer:getFillGreen(i)/255,
            b=layer:getFillBlue(i)/255,a=layer:getFillAlpha(i)/255}
    end
    if #list==0 then return end
    if layer.getFont then
        local ok,font=pcall(layer.getFont,layer)
        if ok and font then
            list.font=font
            list.sdf=(font==UIFont.SdfBold or font==UIFont.SdfBoldItalic)
        end
    end
    ctx.layers[id]=list
    return list
end
local function sample(list,z)
    local a=list[1]
    if z>a.z then
        for i=2,#list do
            local b=list[i]
            if z<b.z then
                local t=(z-a.z)/(b.z-a.z)
                return a.r+(b.r-a.r)*t,a.g+(b.g-a.g)*t,a.b+(b.b-a.b)*t,a.a+(b.a-a.a)*t
            end
            a=b
        end
    end
    return a.r,a.g,a.b,a.a
end
local function makeRow(value,font,scale,radius,sub)
    return {text=value,font=font,scale=scale,sub=sub,x=0,y=0,
        bold=not sub and font~=UIFont.SdfBold,radius=sub and radius*.55 or radius}
end
local function line(value,sub,h,radius,run)
    local font=sub and UIFont.Small or (not value:find("[^ -~]") and UIFont.SdfBold or UIFont.Medium)
    local w,fh
    if run then
        w,fh=run.width,run.height
    else
        -- Panel themes must never change the map font's anchor or coverage.
        value=Glyph.display(value,font)
        w,fh=Text.measureNativeWidth(font,value),Text.getFontHeight(font)
    end
    if w<=0 then return end
    -- Bundled rows are fitted together after the native slots are known.
    if run then
        local row=makeRow(value,font,nil,radius,sub)
        row.run,row.bold,row.fw,row.fh=run,false,w,fh
        return row
    end
    local scale=sub and math.min(1,h*.66/fh) or h/fh
    local row=makeRow(value,font,scale,radius,sub)
    row.fw,row.fh=w,fh
    row.width,row.height=w*scale,fh*scale
    return row
end
local function multiline(s)
    return s:gsub("<%s*[Bb][Rr]%s*/?%s*>","\n"):gsub("<[Ll][Ii][Nn][Ee]>","\n")
        :gsub("\\r\\n","\n"):gsub("\\[rn]","\n"):gsub("\r\n","\n"):gsub("\r","\n")
end
local function applyAppearance(record,props,angle,style,tracks)
    local ink,halo,thickness,follows=Renderer.resolveStyle(style,props.source,props,props.explicitInk,tracks)
    record.inherit=props.inherit and follows
    record.r,record.g,record.b,record.a=ink.r or 0,ink.g or 0,ink.b or 0,ink.a or 1
    record.halo,record.haloScale,record.explicitInk,record.source=halo,thickness,props.explicitInk,props.source
    record.haloStyle=haloStyle(style)
    record.shadow=record.haloStyle and style.mapShadow==true
    record.x,record.y=props.x,props.y
    record.minZoom,record.maxZoom=props.minZoom or 0,props.maxZoom or 24
    record.angle=angle
    if angle~=0 then
        local radians=angle*math.pi/180
        record.cosAngle,record.sinAngle=math.cos(radians),math.sin(radians)
    end
end
function Renderer.prepare(props,title,subtitle,ctx)
    if type(title)~="string" or title=="" or not props.x or not props.y then return end
    local id=props.layerID or ""
    local source=id=="cml-author-preview" and props.categoryLayer or id
    local group=groups[(source or ""):gsub("^cml%-always%-","")]
    local angle=(props.rotation or 0)%360
    if not ctx.forceModern and (not group or not ctx.categories[group]) then return end
    local fontId=ctx.mapFont or (Theme.getBigLabelDisplayFont and Theme.getBigLabelDisplayFont()) or (Theme.getMapFont and Theme.getMapFont()) or "native"
    if angle~=0 and not Layout.canRotate(ctx.ui) and (fontId=="native" or not Project.available(ctx.ui)) then return end
    local fills=stops(ctx,id)
    if not fills then return end
    local h=math.max(12,math.min(64,(props.scale or 1)*8))
    local rows,width,height={},0,0
    ctx.tracks=ctx.tracks or {}
    ctx.style=ctx.style or ((Theme.getBigLabelDisplayStyle and Theme.getBigLabelDisplayStyle()) or Theme.getBigLabelStyle())
    if ctx.forceModern and ctx.style.id=="vanilla_print" then
        local prefs=(Theme.getBigLabelDisplayPreferences and Theme.getBigLabelDisplayPreferences()) or Theme.getPreferences()
        prefs.uiMode,prefs.bigLabelStyle="modern","modern_halo"
        ctx.style=Theme.resolveBigLabelStyle(prefs)
    end
    local record={rows=rows,town=group=="Town",fills=fills}
    applyAppearance(record,props,angle,ctx.style,ctx.tracks)
    -- Notes and pack marks inherit their own layer or explicit ink. The
    -- selected town palette must never recolor player-authored handwriting.
    if ctx.note then record.inherit=props.inherit==true end
    local radius=math.min(modern.haloThicknessPx,h*record.haloScale)
    local normalized=ctx.note and title:gsub("\r\n","\n"):gsub("\r","\n") or multiline(title)
    local parts={}
    for part in normalized:gmatch("[^\n]+") do
        local v=ctx.note and part or Registry.singleLine(part)
        if v~="" then parts[#parts+1]=v end
    end
    if #parts==0 then return end
    local mainCount=#parts
    local sub=subtitle and Registry.singleLine(subtitle)
    if sub and sub~="" and sub:lower()~=Registry.singleLine(normalized):lower() then parts[#parts+1]=sub end
    -- Preflight the entire label before measuring. Native UI faces can lack
    -- characters that the bundled atlas is perfectly able to paint.
    local adapter,issue,runs
    if fontId~="native" and Project.available(ctx.ui) then
        adapter,issue=Fonts.resolve({fontId=fontId,fontVersion=1},table.concat(parts,"\n"))
        if adapter then
            runs={}
            for i,v in ipairs(parts) do
                runs[i],issue=Project.prepare(ctx.ui,adapter,v)
                if not runs[i] then adapter,runs=nil,nil;break end
            end
        end
    end
    for i,v in ipairs(parts) do
        local row=line(v,i>mainCount,h,radius,runs and runs[i])
        if row then
            row.syntheticBold=row.bold
            row.bold=row.bold and record.haloStyle
            if not adapter then
                row.y=height
                height=height+row.height+1
                width=math.max(width,row.width)
            end
            rows[#rows+1]=row
        elseif i<=mainCount then return end
    end
    if not adapter then
        height=height-1
        local left,top=-width*(props.anchorX or .5),-height*(props.anchorY or .5)
        for _,row in ipairs(rows) do row.x=left+(width-row.width)/2;row.y=row.y+top end
        record.left,record.right,record.top,record.bottom=left-6,left+width+6,top-6,top+height+6
    end
    record.adapter=adapter
    record.fontIssue=issue
    record.fontId=adapter and adapter.id or "native"
    record.props={fontId=record.fontId}
    if not adapter and angle~=0 and not Layout.canRotate(ctx.ui) then return end
    Layout.init(record,props,group,ctx)
    if adapter then Layout.place({ground=false,mapFont=false},record,h) end
    if not adapter and ctx.ui and record.matchPerspective and
        (ctx.api.getWorldScale or props.groundOverride or ctx.ui._cmlNoGround or ctx.forceModern) and
        (not record.scaleGroup or not Layout.canRotate(ctx.ui)) then return end
    -- Only hide a native rotated symbol if every row can use its layer's font.
    if angle~=0 and not record.scaleGroup then return end
    return record
end
-- The style editor cannot change the text or category in place. Reuse its
-- measured rows and layer stops. Never edit another label's scale cache.
function Renderer.updatePreview(ui,record,props)
    local angle=(props.rotation or 0)%360
    if record.layer~=props.layerID or (record.adapter and not Project.available(ui)) or
        (not record.adapter and angle~=0 and not Layout.canRotate(ui)) then return false end
    record.previewTracks=record.previewTracks or {}
    applyAppearance(record,props,angle,(Theme.getBigLabelDisplayStyle and Theme.getBigLabelDisplayStyle()) or Theme.getBigLabelStyle(),record.previewTracks)
    for _,row in ipairs(record.rows) do row.bold=row.syntheticBold and record.haloStyle end
    record.anchorX,record.anchorY=props.anchorX or .5,props.anchorY or .5
    record.labelScale,record.scaleGroup,record.h=props.scale or 1,{},nil
    return true
end
-- B42 DrawTextSdfRotated takes a screen-space anchor and projects the glyphs.
-- Offsetting that anchor in pixels keeps the outline equally thick on every
-- side even while the ground plane rotates and compresses vertically.
local function shadowOffset(enabled,directions,radius)
    if enabled and directions~=4 then return math.max(1,math.min(4,radius+.5)) end
end
local function extents(rec,row,directions)
    local pad=row.radius
    if directions==4 then pad=pad*math.abs(offsets[1][1]) end
    local tail=math.max(pad,shadowOffset(rec.shadow,directions,row.radius) or 0)
    return pad,math.max(tail,row.bold and 1 or 0),tail
end
local function drawMapFont(ui,rec,row,n,above)
    local java=ui.javaObject
    local x,y=rec.sx+row.dx,rec.sy+row.dy
    if above then x,y=x+row.upX,y+row.upY end
    local r,g,b,a=rec.red,rec.green,rec.blue,rec.alpha
    if row.sub then r,g,b=subInk.r,subInk.g,subInk.b end
    local edge=ThemeData.labelEdge(r,g,b,rec.halo)
    local shadow=shadowOffset(rec.shadow,n,row.radius)
    if row.radius==0 then n=0 end
    if row.run then
        if shadow then assert(Project.draw(ui,row.run,x+shadow,y+shadow,0,0,0,shadowAlpha*a)) end
        for j=1,n do
            local d=offsets[j]
            assert(Project.draw(ui,row.run,x+d[1]*row.radius,y+d[2]*row.radius,edge.r,edge.g,edge.b,edge.a*a))
        end
        assert(Project.draw(ui,row.run,x,y,r,g,b,a))
        return n+1+(shadow and 1 or 0)
    end
    if shadow then
        java:DrawTextSdfRotated(rec.layer,row.text,x+shadow,y+shadow,0,0,rec.angle,row.mapScale,rec.ground,rec.applyZoom,0,0,0,shadowAlpha*a)
    end
    for j=1,n do
        local d=offsets[j]
        java:DrawTextSdfRotated(rec.layer,row.text,x+d[1]*row.radius,y+d[2]*row.radius,
            0,0,rec.angle,row.mapScale,rec.ground,rec.applyZoom,edge.r,edge.g,edge.b,edge.a*a)
    end
    java:DrawTextSdfRotated(rec.layer,row.text,x,y,0,0,rec.angle,row.mapScale,rec.ground,rec.applyZoom,r,g,b,a)
    return n+1+(shadow and 1 or 0)
end
local function draw(ui,row,x,y,r,g,b,alpha,n,haloColor,hasShadow)
    local left,top=math.floor(x+row.x+.5),math.floor(y+row.y+.5)
    if row.sub then r,g,b=subInk.r,subInk.g,subInk.b end
    local halo=haloColor
    local shadow=shadowOffset(hasShadow,n,row.radius)
    -- Retain light custom ink; reverse its contour instead of replacing the ink.
    if row.radius==0 then n=0
    else halo=ThemeData.labelEdge(r,g,b,halo) end
    if shadow then ui:drawTextZoomed(row.text,left+shadow,top+shadow,row.scale,0,0,0,shadowAlpha*alpha,row.font) end
    for j=1,n do
        local d=offsets[j]
        ui:drawTextZoomed(row.text,left+d[1]*row.radius,top+d[2]*row.radius,row.scale,
            halo.r,halo.g,halo.b,halo.a*alpha,row.font)
    end
    if row.bold then ui:drawTextZoomed(row.text,left+1,top,row.scale,r,g,b,alpha,row.font) end
    ui:drawTextZoomed(row.text,left,top,row.scale,r,g,b,alpha,row.font)
    return n+(row.bold and 2 or 1)+(shadow and 1 or 0)
end
local function sampleRun(ui,text,font,scale,fontId)
    if not fontId or fontId=="native" then return end
    Fonts.poll()
    local cache=ui._cmlLabelSampleRuns
    local revision=Fonts.revision()
    if not cache or cache.widget~=ui.javaObject or cache.revision~=revision then
        cache={widget=ui.javaObject,revision=revision,size=0,runs={}}
        ui._cmlLabelSampleRuns=cache
    end
    local key=fontId.."\000"..tostring(font).."\000"..text
    local run=cache.runs[key]
    if not run then
        local adapter,why=Fonts.resolve({fontId=fontId,fontVersion=1},text)
        if not adapter then return nil,nil,nil,
            (why=="glyph" or why=="missing") and "missing" or why=="loading" and "loading" or "unavailable" end
        local ok,width=pcall(adapter.measure,adapter,font,text)
        if not ok or type(width)~="number" or not (width>=0 and width<1e8) then return nil,nil,nil,"unavailable" end
        run={adapter=adapter,width=width}
        if cache.size>=16 then cache.runs,cache.size={},0 end
        cache.runs[key]=run;cache.size=cache.size+1
        cache.revision=Fonts.revision()
    end
    if run.adapter.id=="ink" and not ui.drawSubTexture then return nil,nil,nil,"unavailable" end
    local context=(font==UIFont.SdfBold or font==UIFont.SdfBoldItalic) and "sdf" or "map"
    local fit,dy=Fonts.fit(run.adapter,Text.getFontHeight(font)*scale,font,context,text)
    return run,fit,dy
end
function Renderer.measureSample(ui,text,font,scale,fontId)
    local run,fit,_,issue=sampleRun(ui,text,font,scale,fontId)
    if run then
        return run.width*fit,run.adapter:height(font)*fit
    end
    return Text.measureNativeWidth(font,Glyph.display(text,font))*scale,Text.getFontHeight(font)*scale,issue
end
-- Studio panels only need the horizontal face, never the map's projection pages.
local function drawFlatSample(ui,adapter,row,x,y,scale,ink,halo,n,hasShadow)
    local r,g,b,a=ink.r,ink.g,ink.b,ink.a or 1
    if row.sub then r,g,b=subInk.r,subInk.g,subInk.b end
    local shadow=shadowOffset(hasShadow,n,row.radius)
    if shadow then adapter:drawFlat(ui,row.text,x+shadow,y+shadow,scale,{r=0,g=0,b=0,a=shadowAlpha*a}) end
    if row.radius==0 then n=0 end
    if n>0 then
        local edge=ThemeData.labelEdge(r,g,b,halo)
        local color={r=edge.r,g=edge.g,b=edge.b,a=edge.a*a}
        for i=1,n do
            local d=offsets[i]
            adapter:drawFlat(ui,row.text,x+d[1]*row.radius,y+d[2]*row.radius,scale,color)
        end
    end
    adapter:drawFlat(ui,row.text,x,y,scale,{r=r,g=g,b=b,a=a})
    return n+1+(shadow and 1 or 0)
end
function Renderer.drawSample(ui,text,font,left,top,scale,ink,halo,radius,sub,options)
    local style=options and options.style
    local outlined=haloStyle(style)
    local shadow=style and outlined and style.mapShadow==true
    local n=options and options.moving and 4 or 8
    local row=makeRow(text,font,scale,outlined and math.min(modern.haloThicknessPx,radius or 0) or 0,sub)
    row.bold=row.bold and outlined
    local run,fit,dy,issue
    if not style or style.id~="vanilla_print" then
        run,fit,dy,issue=sampleRun(ui,text,font,scale,options and options.fontId)
    end
    if run then
        local ok,count=pcall(drawFlatSample,ui,run.adapter,row,left,top+dy,fit,ink,halo,n,shadow)
        if ok then return count end
        issue="unavailable"
    end
    row.text=Glyph.display(text,font)
    return draw(ui,row,left,top,ink.r,ink.g,ink.b,ink.a or 1,n,halo,shadow),issue
end
-- B42 projects the ground plane affinely, including during isometric rotation.
-- Check the opposite corner and determinant before using that approximation.
-- Only the coarse filter uses this math. Exact placement stays with the map API.
local function candidates(c,records,x,y,u,v,p,q)
    local base=c.base
    if base and base.records==records and base.width==c.width and base.height==c.height
        and math.abs(base.x-x)<=32 and math.abs(base.y-y)<=32
        and math.abs(base.u-u)<=32 and math.abs(base.v-v)<=32
        and math.abs(base.p-p)<=32 and math.abs(base.q-q)<=32 then
        return base.list
    end
    local list={}
    c.base={records=records,width=c.width,height=c.height,x=x,y=y,u=u,v=v,p=p,q=q,list=list}
    -- Weight the 32px camera budget by each affine coefficient. This also
    -- covers modded locations far outside the triangle. Allow for float error.
    for _,rec in ipairs(records) do
        local a,b=rec.x/16384,rec.y/16384
        local margin=36*(math.abs(1-a-b)+math.abs(a)+math.abs(b))+4
        local sx,sy=x+a*(u-x)+b*(p-x),y+a*(v-y)+b*(q-y)
        local reach=rec.reach
        if sx+(reach or rec.right)>=-margin and sx+(reach and -reach or rec.left)<=c.width+margin and
             sy+(reach or rec.bottom)>=-margin and sy+(reach and -reach or rec.top)<=c.height+margin then
            list[#list+1]=rec
        end
    end
    return list
end
-- Sweep left-to-right. A subtitle is queried at its last painted column.
-- All earlier title starts are eligible; on each scanline we need just
-- the two furthest right edges belonging to distinct towns to exclude self.
-- Long labels and dense stacks never cause pairwise candidate scans.
local function layoutSubtitles(c)
    c.hiddenSubs,c.aboveSubs=nil,nil
    c.townScanlines=0
    local n,hasSub=0,false
    for _,rec in ipairs(c.visible) do
        if rec.town then
            n=n+1
            local tail=rec.rows[#rec.rows]
            if tail.sub and not tail.skip then hasSub=true end
        end
    end
    if n<2 or not hasSub then return end
    local starts,queries={},{}
    local hidden,owner,last,other,available={},{},{},{},{}
    c.hiddenSubs=hidden
    local columns={}
    -- Ignore the fractional part of a pure pan during pixel snapping.
    -- Two adjacent rows should not alternate on/off due to independent
    -- rounding of their final draw positions.
    local fx,fy=c.x-math.floor(c.x+.5),c.y-math.floor(c.y+.5)
    for _,rec in ipairs(c.visible) do
        if rec.town then
            for _,row in ipairs(rec.rows) do
                local x,y=math.floor(rec.sx+(row.x1 or row.x)-fx+.5),math.floor(rec.sy+(row.y1 or row.y)-fy+.5)
                local pad,rightPad,bottomPad=extents(rec,row,c.directions)
                local l=math.max(0,math.floor(x-pad))
                local w=row.x2 and row.x2-row.x1 or row.width
                local h=row.y2 and row.y2-row.y1 or row.height
                local r=math.min(c.width,math.ceil(x+w+rightPad))-1
                local t=math.max(0,math.floor(y-pad))
                local b=math.min(c.height,math.ceil(y+h+bottomPad))-1
                if not row.skip and l<=r and t<=b then
                    local events=row.sub and queries or starts
                    local column=row.sub and r or l
                    if not starts[column] and not queries[column] then columns[#columns+1]=column end
                    events[column]={rec=rec,edge=row.sub and l or r,t=t,b=b,next=events[column]}
                    -- Keep a crowded subtitle if there is a clear, fully
                    -- visible slot above the title. Test both placements in
                    -- the same bounded sweep; never move a town's anchor.
                    if row.sub and row.upY then
                        local ax,ay=x+row.upX,y+row.upY
                        local al,ar=math.floor(ax-pad),math.ceil(ax+w+rightPad)-1
                        local at,ab=math.floor(ay-pad),math.ceil(ay+h+bottomPad)-1
                        if al>=0 and ar<c.width and at>=0 and ab<c.height then
                            if not starts[ar] and not queries[ar] then columns[#columns+1]=ar end
                            available[rec]=true
                            queries[ar]={rec=rec,edge=al,t=at,b=ab,above=true,next=queries[ar]}
                        end
                    end
                end
            end
        end
    end
    local lines=0
    table.sort(columns)
    for _,column in ipairs(columns) do
        local e=starts[column]
        while e do
            local rec,r=e.rec,e.edge
            for y=e.t,e.b do
                lines=lines+1
                if not last[y] or r>last[y] then
                    if owner[y]~=rec then other[y]=last[y] end
                    owner[y],last[y]=rec,r
                elseif owner[y]~=rec and (not other[y] or r>other[y]) then
                    other[y]=r
                end
            end
            e=e.next
        end
        e=queries[column]
        while e do
            for y=e.t,e.b do
                lines=lines+1
                local edge=last[y]
                if owner[y]==e.rec then edge=other[y] end
                if edge and edge>=e.edge then
                    if e.above then available[e.rec]=nil else hidden[e.rec]=true end
                    break
                end
            end
            e=e.next
        end
    end
    local above={}
    for rec in pairs(available) do
        if hidden[rec] then hidden[rec]=nil;above[rec]=true end
    end
    c.aboveSubs=above
    c.townScanlines=lines
end
local function project(ui,api,records,z,c)
    local x,y=api:worldToUIX(0,0),api:worldToUIY(0,0)
    local u,v=api:worldToUIX(16384,0),api:worldToUIY(16384,0)
    local p,q=api:worldToUIX(0,16384),api:worldToUIY(0,16384)
    local moved=c.x~=x or c.y~=y or c.u~=u or c.v~=v or c.p~=p or c.q~=q or c.zoom~=z
    c.projections=3
    local now=getTimestampMs and getTimestampMs()
    if moved and c.x and now then c.untilMs=now+150 end
    local directions=c.untilMs and now and now<c.untilMs and 4 or 8
    local changed=c.directions~=directions
    c.directions=directions
    if not moved and c.records==records and c.width==ui.width and c.height==ui.height then
        -- Restoring the shadow can change collisions without a new projection.
        if changed then layoutSubtitles(c) end
        return
    end
    c.x,c.y,c.u,c.v,c.p,c.q,c.zoom=x,y,u,v,p,q,z
    c.records,c.width,c.height=records,ui.width,ui.height
    local dx,dy=api:worldToUIX(16384,16384),api:worldToUIY(16384,16384)
    c.projections=4
    local affine=math.abs((u-x)*(q-y)-(v-y)*(p-x))>.001 and
        math.abs(dx-u-p+x)<2 and math.abs(dy-v-q+y)<2 and
        math.max(math.abs(x),math.abs(y),math.abs(u),math.abs(v),math.abs(p),math.abs(q))<4000000
    Layout.camera(c,ui,api,affine)
    if affine then
        records=candidates(c,records,x,y,u,v,p,q)
    else
        c.base=nil
    end
    local count=0
    c.visibleEpoch={}
    for _,rec in ipairs(records) do
        if z>=rec.minZoom and z<=rec.maxZoom then
            local r,g,b,a=sample(rec.fills,z)
            if not rec.inherit then r,g,b,a=rec.r,rec.g,rec.b,a*rec.a end
            if a>0 then
                Layout.place(c,rec)
                local sx,sy=api:worldToUIX(rec.x,rec.y),api:worldToUIY(rec.x,rec.y)
                c.projections=c.projections+1
                if sx+rec.right>=0 and sx+rec.left<=ui.width and sy+rec.bottom>=0 and sy+rec.top<=ui.height then
                    count=count+1
                    rec.sx,rec.sy,rec.red,rec.green,rec.blue,rec.alpha=sx,sy,r,g,b,a
                    rec.visibleEpoch=c.visibleEpoch
                    c.visible[count]=rec
                end
            end
        end
    end
    for i=#c.visible,count+1,-1 do c.visible[i]=nil end
    layoutSubtitles(c)
end
-- Bounds of the visible ink in map-widget coordinates, including translated
-- subtitles. Never reuse a culled label's old coordinates for hit testing.
function Renderer.bounds(rec,frame)
    if not rec.sx or (frame and rec.visibleEpoch~=frame.visibleEpoch) then return end
    local l,t,r,b=math.huge,math.huge,-math.huge,-math.huge
    for _,row in ipairs(rec.rows) do
        local hidden=row.sub and frame and (frame.hideEnglish or (frame.hiddenSubs and frame.hiddenSubs[rec]))
        if not row.skip and not hidden then
            local above=row.sub and frame and frame.aboveSubs and frame.aboveSubs[rec]
            local x,y=rec.sx+(above and row.upX or 0),rec.sy+(above and row.upY or 0)
            local pad,rightPad,bottomPad=extents(rec,row,frame and frame.directions)
            l,t=math.min(l,x+(row.x1 or row.x)-pad),math.min(t,y+(row.y1 or row.y)-pad)
            r,b=math.max(r,x+(row.x2 or row.x+row.width)+rightPad),math.max(b,y+(row.y2 or row.y+row.height)+bottomPad)
        end
    end
    if l<=r then return l,t,r,b end
end
function Renderer.render(ui,records,preview,force)
    local api=ui.mapAPI
    local frameKey=preview and "_cmlLabelPreviewFrame" or force and "_cmlForcedLabelFrame" or "_cmlLabelFrame"
    if not records or #records==0 or (not force and api.getBoolean and (not api:getBoolean("PlaceNames") or api:getBoolean("Symbols")==false)) then
        ui[frameKey]=nil
        return 0
    end
    local c=ui[frameKey] or {visible={}}
    ui[frameKey]=c
    project(ui,api,records,api:getZoomF(),c)
    local n=c.directions
    -- An already built overlay can survive a transient translator reset.
    local hideEnglish=records.englishOnly and not Locale.allowsEnglishSubtitle()
    local canRestore=records.onRotationFailure~=nil or records.restoreRequested
    c.hideEnglish=hideEnglish
    c.calls,c.rows=0,0
    for _,rec in ipairs(c.visible) do
        for _,row in ipairs(rec.rows) do
            if not row.skip and not (row.sub and (hideEnglish or (c.hiddenSubs and c.hiddenSubs[rec]))) then
                local calls
                local above=row.sub and c.aboveSubs and c.aboveSubs[rec]
                local invalid=rec.matchPerspective and c.invalidPlane and (rec.adapter or canRestore)
                if not invalid and (row.run or ((rec.ground or rec.useMapFont) and not ui._cmlNoGround)) then
                    local ok,value=pcall(drawMapFont,ui,rec,row,n,above)
                    if ok then calls=value
                    elseif preview then return false
                    elseif not row.run then
                        -- A map replacement can expose an incompatible Java
                        -- widget. Reflow horizontally on the next frame.
                        ui._cmlNoGround,ui._cmlFailedMapWidget=true,ui.javaObject
                        ui[frameKey]=nil
                    end
                end
                if not calls and (row.run or rec.angle~=0 or invalid or
                    (rec.matchPerspective and c.ground and canRestore)) then
                    if preview then return false end
                    -- A widget replacement may lose Java support after sync.
                    -- Restore native rotation next sync without disabling flat labels.
                    rec.visibleEpoch=nil
                    if invalid then ui._cmlBadPolygon=ui.javaObject end
                    if invalid or not row.run then ui._cmlNoGround,ui._cmlFailedMapWidget=true,ui.javaObject end
                    if records.onRotationFailure then
                        records.restoreRequested=true
                        records.onRotationFailure(false)
                        records.onRotationFailure=nil
                    end
                    calls=0
                end
                c.calls=c.calls+(calls or draw(ui,row,rec.sx,rec.sy+(above and row.upY or 0),rec.red,rec.green,rec.blue,rec.alpha,n,rec.halo,rec.shadow))
                if calls~=0 then c.rows=c.rows+1 end
            end
        end
    end
    return #c.visible
end
return Renderer
