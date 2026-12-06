#!/usr/bin/env node
// Shop extras playtest (Part 2 step 3), fired from the client like the Armory does:
//   wishlist a skin -> "Wishlist" lists it; buy it -> Credits drop by its price, it leaves the
//   wishlist and a "PurchaseHistory" entry appears; equip it -> "Skins" has it and a freshly built
//   AR-47 world model takes the skin colour; equip again -> the skin comes off; a pass-only skin
//   (Obsidian) can't be bought.
import { StudioMcp } from './mcp.mjs';

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const mcp = await new StudioMcp().init();
let studio;
const run = async (dm, code, t = 90000) => { for (let a = 1; ; a++) { try { return await mcp.call('execute_luau', { studio_id: studio.id, datamodel_type: dm, code }, t); } catch (e) { if (a >= 4 || !/not reachable|No OnInvoke/.test(e.message)) throw e; await sleep(3000); } } };
const checks = [];
const check = (n, ok, d) => { checks.push(!!ok); console.log(`${ok ? 'PASS' : 'FAIL'}  ${n}${d !== undefined ? `  (${d})` : ''}`); };
const dev = (cmd) => run('Server', `local p = game.Players:GetPlayers()[1] or game.Players.PlayerAdded:Wait() return tostring(game.ServerStorage:WaitForChild("CrosswireDev"):Invoke(${JSON.stringify(cmd)}, p.UserId))`);
const attr = async (name) => run('Server', `local v = game.Players:GetPlayers()[1]:GetAttribute(${JSON.stringify(name)}) return if v == nil then "" else tostring(v)`);
const fire = (remote, ...args) => run('Client', `game.ReplicatedStorage:FindFirstChild(${JSON.stringify(remote)}, true):FireServer(${args.join(', ')}) task.wait(1.2) return "ok"`);
const SKIN = 'ar47_vandal_desert_line';
try {
  studio = (JSON.parse(await mcp.call('list_roblox_studios')).studios ?? [])[0];
  if (studio.mode !== 'Play') { await mcp.call('start_stop_play', { studio_id: studio.id, is_start: true }, 120000).catch(() => {}); await sleep(10000); }
  for (let i = 0; i < 20 && (await attr('ProfileLoaded')) !== 'true'; i++) await sleep(1000);
  await dev('/cwcr 5000');
  await sleep(800);

  await fire('ShopWishlist', JSON.stringify(SKIN), 'true');
  check('wishlist lists the skin', (await attr('Wishlist')).split(',').includes(SKIN), await attr('Wishlist'));

  const c0 = Number(await attr('Credits'));
  await fire('ShopBuy', `{${JSON.stringify(SKIN)}}`);
  const c1 = Number(await attr('Credits'));
  check('buying charges the skin price (400)', c0 - c1 === 400, `${c0} -> ${c1}`);
  check('bought skin is owned', (await attr('Owned')).split(',').includes(SKIN));
  check('bought skin leaves the wishlist', !(await attr('Wishlist')).split(',').includes(SKIN), await attr('Wishlist'));
  const history = JSON.parse((await attr('PurchaseHistory')) || '[]');
  const last = history[history.length - 1] ?? {};
  check('purchase history records it', (last.ids ?? []).includes(SKIN) && last.credits === 400, JSON.stringify(last));

  await fire('ShopEquip', JSON.stringify(SKIN));
  const skins = JSON.parse((await attr('Skins')) || '{}');
  check('equipping puts the skin on the AR-47', skins.ar47_vandal === SKIN, JSON.stringify(skins));
  const color = await run('Server', `
    local RS = game.ReplicatedStorage
    local Skins = require(RS.CrosswireShared.Skins)
    local RigBuilder = require(RS.CrosswireShared.Weapons.RigBuilder)
    local Registry = require(RS.CrosswireShared.Weapons.Registry)
    local p = game.Players:GetPlayers()[1]
    local b = RigBuilder.build(Registry.get("ar47_vandal").asset)
    Skins.apply(b.parts, Skins.equippedBy(p, "ar47_vandal"))
    local c = b.parts.Body.Color
    b.model:Destroy()
    return string.format("%d,%d,%d", c.R * 255 + 0.5, c.G * 255 + 0.5, c.B * 255 + 0.5)`);
  check('skinned AR-47 body takes the Desert Line colour', color === '194,176,138', color);

  await fire('ShopEquip', JSON.stringify(SKIN));
  const skins2 = JSON.parse((await attr('Skins')) || '{}');
  check('equipping again takes the skin off', skins2.ar47_vandal === undefined, JSON.stringify(skins2));

  const c2 = Number(await attr('Credits'));
  await fire('ShopBuy', '{"ar47_vandal_obsidian"}');
  check('pass-only Obsidian skin is not for sale', Number(await attr('Credits')) === c2 && !(await attr('Owned')).split(',').includes('ar47_vandal_obsidian'));

  const log = await mcp.call('get_console_output', { studio_id: studio.id }).catch(() => '');
  const errs = log.split('\n').filter((l) => /Skins\.luau|ShopSystem|MyItemsPanel|ShopScreen|Preview\.luau/.test(l) && /error|Error|attempt/.test(l));
  check('no shop / skin errors', errs.length === 0, errs[0]);
} catch (e) { check('playtest ran', false, e.message); }
finally {
  if (studio) await mcp.call('start_stop_play', { studio_id: studio.id, is_start: false }).catch(() => {});
  mcp.close();
  const f = checks.filter((c) => !c).length; console.log(`\n${checks.length - f}/${checks.length} checks passed`); process.exit(f ? 1 : 0);
}
