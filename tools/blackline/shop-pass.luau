--!strict
-- Apply to the saved Career storefront after the compatibility patches.
return function(cl:any, _sh:any, _sv:any, _put:any, replace:any)
	local store = cl.Screens.Storefront
	local function edit(old:string, new:string)
		replace(store,old,new)
	end

	-- Keep the original species order for colors and skills after filtering.
	edit("local function build()",[=[local function petIndex(item:any):number
	return table.find(Rules.Names,item.id:sub(5)) or 1
end
local function matches(item:any,query:string):boolean
	if query=="" then return true end
	local pet=item.collection=="Companions"
	local n=petIndex(item)
	local text=string.lower(table.concat({
		item.displayName,item.id,item.description or "",item.rarity or "",item.role or "",
		if pet then roles[n] else "",if pet then skills[n] else "",
		if pet then ({"eagle bird","robot dog","frog turtle","wolf frost volt blue futuristic"})[n] else "",
	}," "))
	for token in string.lower(query):gmatch("%S+") do
		if not text:find(token,1,true) then return false end
	end
	return true
end
local function build()]=])
	edit("then accents[i] else orange","then accents[petIndex(items[i])] else orange")
	edit("then accents[index] else orange","then accents[petIndex(item)] else orange")
	edit('"BREAKWATER   /   " .. roles[index]','"ALL MAPS   /   " .. roles[petIndex(item)]')
	edit('"BREAKWATER    /    COMPANIONS"','"ALL MAPS    /    COMPANIONS"')
	edit("desc.Text = skills[index]",[=[local lv=Rules.level(xp)
			local bonus=1+(lv-1)*Rules.Upgrade
			local detail=if id=="Aerie" then (if Input.TouchEnabled then "Fly Aerie  /  Zoom  /  Dive" else "Y   Fly     Z   Zoom     F   Dive")
				elseif id=="Buoy" then string.format("Radar every %.1fs",Rules.ScanPeriod/bonus)
				elseif id=="Brineback" then string.format("Stomp %d   /   Venom %d",math.floor(Rules.StompDamage*bonus),math.floor(Rules.PoisonDamage*bonus))
				else string.format("Gaze %d   /   %s",math.floor(Rules.GazeDamage*bonus),if lv>=2 then "Horns active" else "Horns at Lv 2")
			if Styles.skills[selected] then
				detail=if selected=="CairnFrost" then "Mark   /   Heal on bite   /   Ice burst" else "Chain   /   Fast dash   /   Pulse"
			end
			desc.TextSize=if Styles.skills[selected] then 11 else 13
			desc.Text=(Styles.summary(selected) or skills[petIndex(item)]).."\n"..detail
			desc.Size=UDim2.fromOffset(228,if pet then 34 else 51)]=])
	edit("desc.Text = item.description","desc.Size=UDim2.fromOffset(228,51)\n\t\tdesc.Text = item.description")
	edit('then "MAX BOND"', 'then string.format("MAX BOND   /   %d XP",xp)')
	edit('string.format("%d XP TO BOND LEVEL %d", cap - xp, Rules.level(xp) + 1)','string.format("%d / %d XP   /   %d TO LV %d",xp,cap,cap-xp,lv+1)')

	edit("local function category(n: number, selected: number?)",[=[local search:TextBox=Kit.new("TextBox",{
		Name="Search",PlaceholderText="Search this tab",Text="",ClearTextOnFocus=false,
		TextColor3=white,PlaceholderColor3=muted,BackgroundColor3=ink,BorderSizePixel=0,
		Size=UDim2.fromOffset(184,42),Position=UDim2.fromOffset(428,0),
		TextSize=15,Font=Enum.Font.GothamMedium,TextXAlignment=Enum.TextXAlignment.Left,ZIndex=5,
	},body)
	Kit.new("UICorner",{CornerRadius=UDim.new(0,6)},search)
	Kit.new("UIPadding",{PaddingLeft=UDim.new(0,10),PaddingRight=UDim.new(0,42)},search)
	local rim=Kit.new("UIStroke",{ApplyStrokeMode=Enum.ApplyStrokeMode.Border,Color=orange,Transparency=.62},search)
	local erase=button(body,"ClearSearch","X",570,0,42,42)
	erase.ZIndex=7
	erase.Visible=false
	local empty=button(body,"NoMatches","NO MATCHES    /    CLEAR SEARCH",0,50,756,226)
	empty.Visible=false
	local function category(n: number, selected: number?)]=])
	edit("(i - 1) * 136, 0, 131, 42","(i - 1) * 107, 0, 102, 42")
	edit("tabButtons[i] = b","b.TextSize=12\n\t\ttabButtons[i] = b")
	edit('556, 0, 198, 42, 16','618, 0, 136, 42, 15')
	edit('and item.kind ~= "Banner" then','and matches(item,search.Text) then')
	edit('strip.CanvasSize = UDim2.fromOffset',[=[stage.Visible=#items>0
		panel.Visible=#items>0
		empty.Visible=#items==0
		erase.Visible=search.Text~=""
		if #items==0 then
			clear()
			view:setActive(false)
			refresh()
			return
		end
		strip.CanvasSize = UDim2.fromOffset]=])
	edit("for i, name in tabs do",[=[local revision=0
	empty.Activated:Connect(function() search.Text="" end)
	erase.Activated:Connect(function() search.Text="" end)
	search.Focused:Connect(function() rim.Transparency=0 end)
	search.FocusLost:Connect(function() rim.Transparency=.62 end)
	search:GetPropertyChangedSignal("Text"):Connect(function()
		revision+=1
		local query=revision
		task.delay(.12,function()
			if m:isOpen() and query==revision then category(page) end
		end)
	end)
	for _,id in Rules.Names do
		player:GetAttributeChangedSignal("PetXP_"..id):Connect(function()
			if m:isOpen() and page==1 and items[index] and items[index].id=="pet_"..id then
				selectAt(index)
			end
		end)
	end
	for i, name in tabs do]=])
	edit("category(i)","search.Text=\"\"\n\t\t\trevision+=1\n\t\t\tcategory(i)")
end
