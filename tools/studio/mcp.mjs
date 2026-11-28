// Minimal MCP stdio client for Roblox Studio's built-in MCP server (StudioMCP.exe).
// Used by tools/studio/sync.mjs so the repo can be pushed into an open Studio without Rojo.
// Studio must be running with its MCP server enabled (Studio Assistant / MCP settings).
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';

export function findStudioMcp() {
  const versions = path.join(process.env.LOCALAPPDATA ?? '', 'Roblox', 'Versions');
  if (!fs.existsSync(versions)) return null;
  const candidates = fs
    .readdirSync(versions)
    .map((d) => path.join(versions, d, 'StudioMCP.exe'))
    .filter((p) => fs.existsSync(p))
    .map((p) => ({ p, t: fs.statSync(p).mtimeMs }))
    .sort((a, b) => b.t - a.t);
  return candidates[0]?.p ?? null;
}

export class StudioMcp {
  constructor(exe = findStudioMcp()) {
    if (!exe) throw new Error('StudioMCP.exe not found under %LOCALAPPDATA%\\Roblox\\Versions');
    this.child = spawn(exe, [], { stdio: ['pipe', 'pipe', 'pipe'] });
    this.buffer = '';
    this.pending = new Map();
    this.nextId = 1;
    this.child.stdout.on('data', (chunk) => {
      this.buffer += chunk.toString('utf8');
      let idx;
      while ((idx = this.buffer.indexOf('\n')) >= 0) {
        const line = this.buffer.slice(0, idx).trim();
        this.buffer = this.buffer.slice(idx + 1);
        if (!line) continue;
        let msg;
        try { msg = JSON.parse(line); } catch { continue; }
        if (msg.id !== undefined && this.pending.has(msg.id)) {
          this.pending.get(msg.id)(msg);
          this.pending.delete(msg.id);
        }
      }
    });
  }

  request(method, params, timeoutMs = 120000) {
    const id = this.nextId++;
    this.child.stdin.write(JSON.stringify({ jsonrpc: '2.0', id, method, params }) + '\n');
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        if (this.pending.has(id)) {
          this.pending.delete(id);
          reject(new Error(`timeout waiting for ${method}`));
        }
      }, timeoutMs);
      this.pending.set(id, (msg) => {
        clearTimeout(timer);
        resolve(msg);
      });
    });
  }

  async init() {
    await this.request('initialize', {
      protocolVersion: '2025-06-18',
      capabilities: {},
      clientInfo: { name: 'crosswire-sync', version: '1.0' },
    }, 30000);
    this.child.stdin.write(JSON.stringify({ jsonrpc: '2.0', method: 'notifications/initialized' }) + '\n');
    return this;
  }

  async call(name, args = {}, timeoutMs = 300000) {
    const res = await this.request('tools/call', { name, arguments: args }, timeoutMs);
    if (res.error) throw new Error(res.error.message ?? JSON.stringify(res.error));
    const text = (res.result?.content ?? []).filter((c) => c.type === 'text').map((c) => c.text).join('\n');
    if (res.result?.isError) throw new Error(text || `${name} failed`);
    return text;
  }

  close() {
    this.child.stdout.removeAllListeners();
    this.child.kill();
  }
}
