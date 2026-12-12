// Mise en Place — baixa o Excel de fichas técnicas pelo link do OneDrive,
// guarda todas as abas em mep_excel_abas e atualiza os preços em mep_precos.
// Chamado pelo agendamento diário (header x-cron-key) ou pelo botão do app (login de ADM).
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";
import * as XLSX from "npm:xlsx@0.18.5";

const URL_SB = Deno.env.get("SUPABASE_URL")!;
const SERVICE = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const ANON = Deno.env.get("SUPABASE_ANON_KEY")!;
const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-cron-key",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const resp = (obj: unknown, status = 200) =>
  new Response(JSON.stringify(obj), { status, headers: { ...CORS, "Content-Type": "application/json" } });

const MAX_LINHAS = 3000, MAX_COLS = 60;

async function autorizado(req: Request, adm: ReturnType<typeof createClient>) {
  const chave = req.headers.get("x-cron-key");
  if (chave) {
    const { data } = await adm.rpc("mep_confere_cron", { p_chave: chave });
    return data === true;
  }
  const auth = req.headers.get("authorization") || "";
  if (!auth.startsWith("Bearer ")) return false;
  // usuário logado: se o RLS deixar ler a config, é ADM
  const user = createClient(URL_SB, ANON, { global: { headers: { Authorization: auth } } });
  const { data, error } = await user.from("mep_excel_config").select("id").eq("id", 1);
  return !error && !!data && data.length > 0;
}

function b64url(s: string) {
  const bytes = new TextEncoder().encode(s);
  let bin = "";
  bytes.forEach((b) => (bin += String.fromCharCode(b)));
  return btoa(bin).replace(/=+$/, "").replace(/\+/g, "-").replace(/\//g, "_");
}
const ehXlsx = (b: Uint8Array) => b.length > 4 && b[0] === 0x50 && b[1] === 0x4b; // "PK"

// Segue os redirecionamentos do link (sem baixar) e devolve a URL final.
async function resolver(link: string): Promise<{ final: string; passos: string[] }> {
  let u = link;
  const passos: string[] = [];
  for (let i = 0; i < 8; i++) {
    const r = await fetch(u, { redirect: "manual" });
    await r.body?.cancel();
    const loc = r.headers.get("location");
    passos.push(`${r.status} ${new URL(u).host}${new URL(u).pathname.slice(0, 20)}`);
    if (!loc || r.status < 300 || r.status >= 400) break;
    u = new URL(loc, u).toString();
  }
  return { final: u, passos };
}

async function baixar(link: string): Promise<Uint8Array> {
  const { final, passos } = await resolver(link);
  const tentativas: string[] = [];
  // link de "Inserir" (embed): onedrive.live.com/embed?... → /download?...
  if (/\/embed(\?|$)/.test(final)) tentativas.push(final.replace("/embed", "/download"));
  const fu = new URL(final);
  const resid = fu.searchParams.get("resid"), authkey = fu.searchParams.get("authkey");
  if (resid) tentativas.push(`https://onedrive.live.com/download?resid=${encodeURIComponent(resid)}${authkey ? "&authkey=" + encodeURIComponent(authkey) : ""}`);
  tentativas.push(`https://api.onedrive.com/v1.0/shares/u!${b64url(link)}/root/content`);
  tentativas.push(link + (link.includes("?") ? "&" : "?") + "download=1");
  const erros: string[] = [];
  for (const u of tentativas) {
    try {
      const r = await fetch(u, { redirect: "follow" });
      const buf = new Uint8Array(await r.arrayBuffer());
      if (r.ok && ehXlsx(buf)) return buf;
      erros.push(`${r.status}`);
    } catch (e) {
      erros.push(String(e).slice(0, 60));
    }
  }
  throw new Error(`Não consegui baixar o Excel pelo link (${erros.join(" / ")}) [${passos.join(" > ")} → ${fu.host}${fu.pathname}]`);
}

const num = (v: unknown): number | null => {
  if (typeof v === "number") return v;
  const s = String(v ?? "").replace(/[^\d,.-]/g, "");
  if (!s) return null;
  const n = s.includes(",") ? parseFloat(s.replace(/\./g, "").replace(",", ".")) : parseFloat(s);
  return isNaN(n) ? null : n;
};
const norm = (v: unknown) => String(v ?? "").trim().toLowerCase();

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return resp("ok");
  const adm = createClient(URL_SB, SERVICE);
  if (!(await autorizado(req, adm))) return resp({ erro: "não autorizado" }, 401);

  const { data: cfg } = await adm.from("mep_excel_config").select("*").eq("id", 1).single();
  const marca = async (status: string) =>
    await adm.from("mep_excel_config").update({ ultima_sync: new Date().toISOString(), ultimo_status: status }).eq("id", 1);

  try {
    if (!cfg?.link) throw new Error("Link da planilha não configurado.");
    const wb = XLSX.read(await baixar(cfg.link), { type: "array" });
    const agora = new Date().toISOString();

    // 1) todas as abas (valores já calculados, sem fórmulas)
    const abas: Record<string, unknown[][]> = {};
    for (const nome of wb.SheetNames) {
      const linhas = XLSX.utils.sheet_to_json<unknown[]>(wb.Sheets[nome], { header: 1, raw: true, defval: null, blankrows: false })
        .slice(0, MAX_LINHAS)
        .map((l) => {
          const c = (l as unknown[]).slice(0, MAX_COLS);
          while (c.length && (c[c.length - 1] === null || c[c.length - 1] === "")) c.pop();
          return c;
        });
      abas[nome] = linhas;
    }
    const rowsAbas = Object.entries(abas).map(([aba, linhas]) => ({ aba, linhas, atualizado_em: agora }));
    const { error: eAbas } = await adm.from("mep_excel_abas").upsert(rowsAbas);
    if (eAbas) throw new Error("Erro ao gravar abas: " + eAbas.message);
    const nomes = Object.keys(abas);
    await adm.from("mep_excel_abas").delete().not("aba", "in", `(${nomes.map((n) => `"${n.replace(/"/g, '\\"')}"`).join(",")})`);

    // 2) preços
    let nPrecos = 0;
    if (cfg.aba_precos && cfg.col_insumo && cfg.col_preco) {
      const linhas = abas[cfg.aba_precos];
      if (!linhas) throw new Error(`Aba "${cfg.aba_precos}" não encontrada. Abas: ${nomes.join(", ")}`);
      let h = cfg.linha_cabecalho ? cfg.linha_cabecalho - 1 : linhas.findIndex((l) => l.some((c) => norm(c) === norm(cfg.col_insumo)));
      if (h < 0 || !linhas[h]) throw new Error(`Não achei a coluna "${cfg.col_insumo}" na aba "${cfg.aba_precos}".`);
      const cab = linhas[h].map(norm);
      const iI = cab.indexOf(norm(cfg.col_insumo)), iP = cab.indexOf(norm(cfg.col_preco)), iU = cfg.col_un ? cab.indexOf(norm(cfg.col_un)) : -1;
      if (iI < 0 || iP < 0) throw new Error("Colunas de insumo/preço não encontradas no cabeçalho.");
      const porNome: Record<string, { insumo: string; preco: number; unidade: string; atualizado_em: string }> = {};
      for (const l of linhas.slice(h + 1)) {
        const insumo = String(l[iI] ?? "").trim();
        const preco = num(l[iP]);
        if (!insumo || !preco || preco <= 0) continue;
        porNome[insumo.toLowerCase()] = { insumo, preco: Math.round(preco * 10000) / 10000, unidade: iU >= 0 ? String(l[iU] ?? "").trim() : "", atualizado_em: agora };
      }
      const precos = Object.values(porNome);
      if (precos.length) {
        const { error } = await adm.from("mep_precos").upsert(precos, { onConflict: "insumo" });
        if (error) throw new Error("Erro ao gravar preços: " + error.message);
      }
      nPrecos = precos.length;
    }
    const status = `OK · ${nomes.length} abas · ${nPrecos} preços`;
    await marca(status);
    return resp({ ok: true, status, abas: nomes, precos: nPrecos });
  } catch (e) {
    const msg = e instanceof Error ? e.message : String(e);
    await marca("ERRO · " + msg);
    return resp({ ok: false, erro: msg }, 200);
  }
});
