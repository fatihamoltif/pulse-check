// tester-agent.mjs - verifie la chaine OpenAEV -> agent -> machine du jumeau avec une commande
// INOFFENSIVE (affiche le nom de la machine, le compte et l'heure ; ne modifie rien).
// Usage, depuis ce dossier :  node tester-agent.mjs [nom-machine]   (defaut : pc-inf-01)
// Pre-requis : OpenAEV demarre, tunnel 8080 actif (tunnel-openaev.sh), agent installe sur la machine.
import { readFileSync } from "node:fs";

const env = Object.fromEntries(
  readFileSync(new URL("./.env", import.meta.url), "utf8")
    .split(/\r?\n/).filter((l) => l.includes("=") && !l.startsWith("#"))
    .map((l) => [l.slice(0, l.indexOf("=")), l.slice(l.indexOf("=") + 1)]),
);
const BASE = "http://localhost:8080/api";
const H = { Authorization: `Bearer ${env.OPENAEV_ADMIN_TOKEN}`, "Content-Type": "application/json" };
async function api(method, path, body) {
  const r = await fetch(BASE + path, { method, headers: H, body: body && JSON.stringify(body) });
  const txt = await r.text();
  if (!r.ok) throw new Error(`${method} ${path} -> ${r.status} ${txt.slice(0, 400)}`);
  return txt ? JSON.parse(txt) : null;
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const MACHINE = process.argv[2] ?? "pc-inf-01";
const NOM_PAYLOAD = "[pulse-check] Test agent - commande inoffensive";
const COMMANDE = 'Write-Output "[EXERCICE pulse-check] test agent OK"; hostname; whoami; Get-Date -Format o';

// 1. Machine cible
const cible = (await api("GET", "/endpoints")).find((e) => e.asset_name?.toLowerCase() === MACHINE);
if (!cible) throw new Error(`Machine ${MACHINE} absente d'OpenAEV (agent non installe ?)`);
const agent = (cible.asset_agents ?? [])[0];
console.log(`Cible : ${cible.asset_name} (${cible.asset_id}), agent actif=${agent?.agent_active}`);

// 2. Payload "Command" PowerShell (cree une seule fois)
const domaines = await api("GET", "/domains");
const endpointDomain = domaines.find((d) => d.domain_name === "Endpoint").domain_id;
let payload = (await api("POST", "/payloads/search", { page: 0, size: 50, textSearch: NOM_PAYLOAD }))
  .content?.find((p) => p.payload_name === NOM_PAYLOAD);
payload ??= await api("POST", "/payloads", {
  payload_type: "Command", payload_name: NOM_PAYLOAD, payload_source: "MANUAL", payload_status: "VERIFIED",
  payload_platforms: ["Windows"], payload_execution_arch: "ALL_ARCHITECTURES",
  payload_expectations: [], payload_domains: [endpointDomain],
  payload_description: "Verifie que l'agent execute une commande : nom de machine, compte, heure. Ne modifie rien.",
  command_executor: "psh", command_content: COMMANDE, payload_elevation_required: false,
});
console.log(`Payload : ${payload.payload_id}`);

// 3. Contrat d'injection associe au payload
let contrat;
for (let i = 0; i < 10 && !contrat; i++) {
  contrat = (await api("POST", "/injector_contracts/search", { page: 0, size: 20, textSearch: NOM_PAYLOAD }))
    .content?.find((c) => c.injector_contract_labels?.en === NOM_PAYLOAD);
  if (!contrat) await sleep(1000);
}
if (!contrat) throw new Error("Contrat d'injection du payload introuvable");
console.log(`Contrat : ${contrat.injector_contract_id}`);

// 4. Test atomique sur la machine, puis lancement
const test = await api("POST", "/atomic-testings", {
  inject_title: `[pulse-check] Test agent ${MACHINE} ${new Date().toISOString().slice(0, 16)}`,
  inject_description: "Commande inoffensive de verification de l'agent.",
  inject_injector_contract: contrat.injector_contract_id,
  inject_content: { expectations: [] },
  inject_assets: [cible.asset_id],
});
const id = test.inject_id ?? test.atomic_id;
await api("POST", `/atomic-testings/${id}/launch`);
console.log(`Test atomique lance : ${id} (interface : Atomic testings)`);

// 5. Attente du resultat (l'agent interroge OpenAEV toutes les ~30 s)
for (let i = 0; i < 40; i++) {
  await sleep(5000);
  const t = await api("GET", `/atomic-testings/${id}`);
  const st = t.inject_status ?? t.atomic_status;
  const statut = st?.status_name ?? st?.name ?? st;
  process.stdout.write(`  statut : ${JSON.stringify(statut)}\n`);
  if (statut && !["PENDING", "QUEUING", "EXECUTING", "DRAFT"].includes(statut)) {
    const q = `injectId=${id}&targetId=${cible.asset_id}&targetType=ASSETS`;
    for (const tr of await api("GET", `/injects/execution-traces?${q}`)) {
      console.log(`  [${tr.execution_status}] ${tr.execution_action ?? ""} ${tr.execution_message}`);
    }
    break;
  }
}
