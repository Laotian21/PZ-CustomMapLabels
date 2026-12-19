if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local G=require("CML_CanvasGeometry")
local line={kind="line",points={{x=0,y=0},{x=10,y=0}},style={width=2}}
assert(G.contains(line,5,1,1) and not G.contains(line,5,4,1))
local poly={kind="polygon",points={{x=0,y=0},{x=10,y=0},{x=10,y=10},{x=0,y=10}}}
assert(G.contains(poly,5,5) and not G.contains(poly,15,5))
local rect={kind="rect",x=10,y=20,points={{x=10,y=20},{x=20,y=30}},style={width=1}}
assert(G.hitTest({rect},15,25,1)==rect)
G.translate(rect,5,-5);assert(rect.points[1].x==15 and rect.points[1].y==15)
G.scale(rect,{x=15,y=15},2);assert(rect.points[2].x==35 and rect.points[2].y==35)
print("P4 C-a2 geometry and hit tests passed")
