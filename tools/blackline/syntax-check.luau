--!strict
-- Compile every .luau file under src/ (or the paths given) with Lune 0.11.2 and report syntax errors.
-- It checks syntax only, not types, and does not run any game code.
-- Usage, from the repository root:
--   lune run tools/blackline/syntax-check.luau
--   lune run tools/blackline/syntax-check.luau src/server/Systems/CreatorSystem.luau
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")

local files: { string } = {}

local function walk(dir: string)
	for _, name in fs.readDir(dir) do
		local path = dir .. "/" .. name
		if fs.isDir(path) then
			walk(path)
		elseif string.sub(name, -5) == ".luau" then
			table.insert(files, path)
		end
	end
end

if #process.args > 0 then
	for _, arg in process.args do
		if fs.isDir(arg) then
			walk(arg)
		else
			table.insert(files, arg)
		end
	end
else
	walk("src")
end
table.sort(files)

local failed = 0
for _, path in files do
	local ok, err = pcall(luau.compile, fs.readFile(path))
	if not ok then
		failed += 1
		print("FAIL " .. path .. ": " .. tostring(err))
	end
end
print(string.format("syntax-check: %d files, %d failed", #files, failed))
process.exit(if failed == 0 then 0 else 1)
