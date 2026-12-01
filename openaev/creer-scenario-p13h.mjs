// creer-scenario-p13h.mjs - cree dans OpenAEV (local) le mini-scenario P13-H :
// equipes et joueurs FICTIFS, scenario, 5 injects e-mail (communication uniquement).
// Usage, depuis ce dossier :  node creer-scenario-p13h.mjs
// Lit OPENAEV_ADMIN_TOKEN dans .env. Relancable : ce qui existe deja est reutilise.
import { readFileSync } from "node:fs";

const env = Object.fromEntries(
  readFileSync(new URL("./.env", import.meta.url), "utf8")
    .split(/\r?\n/).filter((l) => l.includes("=") && !l.startsWith("#"))
    .map((l) => [l.slice(0, l.indexOf("=")), l.slice(l.indexOf("=") + 1)]),
);
const BASE = "http://localhost:8080/api";
const H = {
  Authorization: `Bearer ${env.OPENAEV_ADMIN_TOKEN}`,
  "Content-Type": "application/json",
};
const MAIL_INDIVIDUEL = "138ad8f8-32f8-4a22-8114-aaa12322bd09"; // "Envoyer des mails individuels"
const DOMAINE = "ch-saintpouls.example.com";

async function api(method, path, body) {
  const r = await fetch(BASE + path, { method, headers: H, body: body && JSON.stringify(body) });
  const txt = await r.text();
  if (!r.ok) throw new Error(`${method} ${path} -> ${r.status} ${txt.slice(0, 300)}`);
  return txt ? JSON.parse(txt) : null;
}

// ------------------------------------------------------------ equipes et joueurs
const EQUIPES = {
  "Soignants": [["c.morel", "Claire", "Morel"]],
  "SOC": [["analyste1", "Analyste", "Un"], ["analyste2", "Analyste", "Deux"]],
  "Direction-DPO": [["direction", "Direction", "CH"], ["dpo", "DPO", "CH"]],
};
const equipesExistantes = await api("GET", "/teams");
const joueursExistants = await api("GET", "/players");
const idEquipe = {};
for (const [nom, membres] of Object.entries(EQUIPES)) {
  let t = equipesExistantes.find((e) => e.team_name === nom);
  t ??= await api("POST", "/teams", { team_name: nom, team_description: "Equipe fictive pulse-check" });
  idEquipe[nom] = t.team_id;
  const ids = [];
  for (const [login, prenom, nomFamille] of membres) {
    const email = `${login}@${DOMAINE}`;
    let p = joueursExistants.find((j) => j.user_email === email);
    p ??= await api("POST", "/players", {
      user_email: email, user_firstname: prenom, user_lastname: nomFamille, user_teams: [t.team_id],
    });
    ids.push(p.user_id);
  }
  await api("PUT", `/teams/${t.team_id}/players`, { team_users: ids });
  console.log(`Equipe ${nom} : ${ids.length} joueur(s)`);
}

// ------------------------------------------------------------ scenario
const NOM = "P13-H - mini (test)";
let sc = (await api("GET", "/scenarios")).find((s) => s.scenario_name === NOM);
sc ??= await api("POST", "/scenarios", {
  scenario_name: NOM,
  scenario_subtitle: "CH Saint-Pouls - vol d'identifiants et pivot SSO",
  scenario_description: "Mini-scenario de test : injects de communication uniquement, joueurs fictifs.",
  scenario_severity: "high",
  scenario_mail_from_name: "Exercice pulse-check",
});
const sid = sc.scenario_id;
await api("PUT", `/scenarios/${sid}/teams/replace`, { scenario_teams: Object.values(idEquipe) });
for (const tid of Object.values(idEquipe)) {
  const membres = await api("GET", `/teams/${tid}/players`);
  await api("PUT", `/scenarios/${sid}/teams/${tid}/players/enable`, {
    scenario_team_players: membres.map((m) => m.user_id),
  });
}
console.log(`Scenario : ${NOM} (${sid})`);

// ------------------------------------------------------------ injects
// Chronologie acceleree pour le test : 1 minute reelle par etape.
const attendu = (nom) => [{
  expectation_type: "MANUAL", expectation_name: nom, expectation_description: null,
  expectation_score: 100, expectation_expectation_group: false, expectation_expiration_time: 3600,
}];
const INJECTS = [
  [0, "Soignants", "[EXERCICE] Mise a jour obligatoire du DPI",
    "<p>[EXERCICE - message simule]</p><p>L'editeur du DPI demande d'installer une mise a jour " +
    "avant ce soir. Ce message est le leurre du scenario : la reaction attendue est de le signaler.</p>",
    "La soignante signale le message suspect"],
  [60, "SOC", "[EXERCICE] Alerte : flux sortant inhabituel depuis PC-INF-01",
    "<p>[EXERCICE] Le pare-feu signale des connexions HTTPS repetees de PC-INF-01 vers une adresse " +
    "externe inconnue. Analysez et qualifiez l'alerte.</p>",
    "Le SOC qualifie l'alerte"],
  [120, "SOC", "[EXERCICE] Alerte : session SSO de c.morel depuis une nouvelle adresse",
    "<p>[EXERCICE] Keycloak montre la session de c.morel utilisee depuis une adresse exterieure, " +
    "alors que la soignante est connectee sur PC-INF-01.</p>",
    "Le SOC revoque la session"],
  [180, "SOC", "[EXERCICE] Alerte : volume anormal de consultations dans le DPI",
    "<p>[EXERCICE] Le compte c.morel a ouvert plusieurs dizaines de dossiers patients fictifs " +
    "en quelques minutes.</p>",
    "Le SOC confine le compte et escalade"],
  [240, "Direction-DPO", "[EXERCICE] Annonce de revente de donnees de sante",
    "<p>[EXERCICE] Un forum annonce la vente de donnees attribuees au CH Saint-Pouls. " +
    "Une decision de crise et l'evaluation de la notification CNIL (72 h) sont attendues.</p>",
    "La direction declenche la cellule de crise"],
];
const existants = await api("GET", `/scenarios/${sid}/injects`);
for (const [delai, equipe, sujet, corps, nomAttendu] of INJECTS) {
  if (existants.some((i) => i.inject_title === sujet)) { console.log(`  = ${sujet}`); continue; }
  await api("POST", `/scenarios/${sid}/injects`, {
    inject_title: sujet,
    inject_injector_contract: MAIL_INDIVIDUEL,
    inject_depends_duration: delai,
    inject_teams: [idEquipe[equipe]],
    inject_content: { subject: sujet, body: corps, encrypted: false, expectations: attendu(nomAttendu) },
    inject_enabled: true,
  });
  console.log(`  + T+${delai / 60} min -> ${equipe} : ${sujet}`);
}
console.log(`\nOuvrir http://localhost:8080 -> Scenarios -> "${NOM}" -> Lancer une simulation.`);
console.log("Les e-mails arrivent dans Mailpit : http://localhost:8025");
