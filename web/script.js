/* =================================================================
   script.js — Logique de l'interface (Groupe 6)
   -----------------------------------------------------------------
   1. Charge la liste des signes reconnus : GET /api/faits
   2. Construit le formulaire (cases à cocher par catégorie)
   3. Envoie les faits cochés : POST /api/diagnostic {"faits": [...]}
   4. Affiche la réponse JSON (contrat du Groupe 1)
   Les identifiants envoyés suivent la convention commune :
   minuscules, sans accents ni espaces, séparateur "_".
   ================================================================= */

'use strict';

const API_FAITS = '/api/faits';
const API_DIAGNOSTIC = '/api/diagnostic';

const CATEGORIES = {
  communs:       { titre: 'Signes communs',      couleur: 'var(--communs)' },
  febriles:      { titre: 'Maladies fébriles',   couleur: 'var(--febriles)' },
  respiratoires: { titre: 'Voies respiratoires', couleur: 'var(--respiratoires)' },
  digestives:    { titre: 'Appareil digestif',   couleur: 'var(--digestives)' },
  autres:        { titre: 'Autres signes',       couleur: 'var(--texte-doux)' }
};

/* Libellés des niveaux de gravité (Groupe 8) */
const NIVEAUX = {
  non_evaluee: 'non évaluée', indetermine: 'indéterminée', faible: 'faible',
  moderee: 'modérée', elevee: 'élevée', critique: 'critique'
};

const el = (id) => document.getElementById(id);
const formulaire = el('formulaire-faits');
const boutonAnalyser = el('bouton-analyser');
const libelles = new Map();   // identifiant -> libellé lisible

/* ---------- Petit utilitaire de création d'éléments ---------- */
function creer(balise, options = {}, enfants = []) {
  const n = document.createElement(balise);
  if (options.classe) n.className = options.classe;
  if (options.texte !== undefined) n.textContent = options.texte;
  if (options.attributs) {
    for (const [k, v] of Object.entries(options.attributs)) n.setAttribute(k, v);
  }
  for (const e of enfants) n.append(e);
  return n;
}

/* ================================================================
   1-2. Chargement des signes et construction du formulaire
   ================================================================ */
async function chargerFaits() {
  const zone = el('liste-categories');
  try {
    const reponse = await fetch(API_FAITS);
    if (!reponse.ok) throw new Error('HTTP ' + reponse.status);
    const donnees = await reponse.json();
    construireFormulaire(donnees.faits || []);
  } catch (e) {
    zone.replaceChildren(creer('p', {
      classe: 'message erreur',
      texte: "Impossible de joindre le serveur Prolog. Lancez « swipl main.pl » puis « start_server. », " +
             "et ouvrez http://localhost:8080/ (ne pas ouvrir index.html directement)."
    }));
  }
}

function construireFormulaire(faits) {
  const zone = el('liste-categories');
  zone.replaceChildren();

  const parCategorie = {};
  for (const f of faits) {
    libelles.set(f.fait, f.libelle);
    (parCategorie[f.categorie] ||= []).push(f);
  }

  for (const cle of Object.keys(CATEGORIES)) {
    const liste = parCategorie[cle];
    if (!liste || liste.length === 0) continue;
    liste.sort((a, b) => a.libelle.localeCompare(b.libelle, 'fr'));

    const pastille = creer('span', { classe: 'pastille' });
    pastille.style.background = CATEGORIES[cle].couleur;
    const legende = creer('legend', {}, [pastille, CATEGORIES[cle].titre]);

    const conteneur = creer('div', { classe: 'liste-faits' });
    for (const f of liste) {
      const caseACocher = creer('input', { attributs: { type: 'checkbox', name: 'fait', value: f.fait } });
      const etiquette = creer('label', {
        classe: 'fait',
        attributs: { title: 'Identifiant : ' + f.fait, 'data-recherche': normaliser(f.libelle + ' ' + f.fait) }
      }, [caseACocher, f.libelle]);
      conteneur.append(etiquette);
    }
    zone.append(creer('fieldset', { classe: 'categorie' }, [legende, conteneur]));
  }
  zone.append(creer('p', { classe: 'aucun', texte: 'Aucun signe ne correspond à la recherche.', attributs: { id: 'aucun-resultat', hidden: '' } }));
  mettreAJourCompteur();
}

/* Recherche insensible aux accents et à la casse */
function normaliser(texte) {
  return texte.normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase().replace(/_/g, ' ');
}

el('recherche').addEventListener('input', (e) => {
  const terme = normaliser(e.target.value.trim());
  let visibles = 0;
  document.querySelectorAll('.categorie').forEach((cat) => {
    let visiblesCat = 0;
    cat.querySelectorAll('.fait').forEach((f) => {
      const ok = terme === '' || f.dataset.recherche.includes(terme);
      f.hidden = !ok;
      if (ok) visiblesCat++;
    });
    cat.hidden = visiblesCat === 0;
    visibles += visiblesCat;
  });
  const aucun = el('aucun-resultat');
  if (aucun) aucun.hidden = visibles > 0;
});

/* ---------- Sélection ---------- */
function faitsCoches() {
  return [...formulaire.querySelectorAll('input[name="fait"]:checked')].map((c) => c.value);
}

function mettreAJourCompteur() {
  const n = faitsCoches().length;
  el('compteur').textContent = n + (n > 1 ? ' signes sélectionnés' : ' signe sélectionné');
  boutonAnalyser.disabled = n === 0;
}

formulaire.addEventListener('change', mettreAJourCompteur);

el('bouton-reinitialiser').addEventListener('click', () => {
  formulaire.querySelectorAll('input[name="fait"]').forEach((c) => { c.checked = false; });
  el('recherche').value = '';
  el('recherche').dispatchEvent(new Event('input'));
  mettreAJourCompteur();
  afficherEtatVide();
});

document.querySelectorAll('[data-exemple]').forEach((bouton) => {
  bouton.addEventListener('click', () => {
    const faits = bouton.dataset.exemple.split(',');
    formulaire.querySelectorAll('input[name="fait"]').forEach((c) => { c.checked = faits.includes(c.value); });
    mettreAJourCompteur();
    envoyerDiagnostic();
  });
});

/* ================================================================
   3. Envoi au serveur : POST /api/diagnostic
   ================================================================ */
formulaire.addEventListener('submit', (e) => {
  e.preventDefault();
  envoyerDiagnostic();
});

async function envoyerDiagnostic() {
  const faits = faitsCoches();
  if (faits.length === 0) {
    afficherMessage('Sélectionnez au moins un signe avant de lancer l\'analyse.', 'info');
    return;
  }
  boutonAnalyser.disabled = true;
  boutonAnalyser.textContent = 'Analyse…';
  try {
    const reponse = await fetch(API_DIAGNOSTIC, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ faits })
    });
    const donnees = await reponse.json();
    if (!reponse.ok || donnees.statut === 'erreur') {
      throw new Error(donnees.message || ('Erreur HTTP ' + reponse.status));
    }
    afficherResultats(donnees);
  } catch (e) {
    afficherMessage('Erreur lors de l\'analyse : ' + e.message, 'erreur');
  } finally {
    boutonAnalyser.textContent = 'Analyser';
    mettreAJourCompteur();
  }
}

/* ================================================================
   4. Affichage de la réponse JSON
   ================================================================ */
function afficherEtatVide() {
  el('zone-message').hidden = true;
  el('zone-resultats').hidden = true;
  el('zone-vide').hidden = false;
}

function afficherMessage(texte, type) {
  const zone = el('zone-message');
  zone.className = 'message ' + type;
  zone.textContent = texte;
  zone.hidden = false;
}

function afficherResultats(data) {
  el('zone-message').hidden = true;
  el('zone-vide').hidden = true;
  el('zone-resultats').hidden = false;

  // Gravité / alerte (Groupe 8)
  const gravite = el('zone-gravite');
  const niveau = String(data.niveau_gravite || 'non_evaluee');
  gravite.className = 'gravite ' + niveau;
  gravite.replaceChildren(
    creer('strong', { texte: 'Niveau de gravité : ' + (NIVEAUX[niveau] || niveau.replace(/_/g, ' ')) }),
    data.alerte || ''
  );

  // Faits envoyés
  const inconnus = new Set(data.faits_non_reconnus || []);
  const zoneFaits = el('faits-envoyes');
  zoneFaits.replaceChildren('Faits analysés : ');
  for (const f of data.faits_recus || []) {
    zoneFaits.append(creer('span', {
      classe: 'etiquette' + (inconnus.has(f) ? ' inconnu' : ''),
      texte: libelles.get(f) || f,
      attributs: { title: inconnus.has(f) ? 'Non utilisé par les bases' : f }
    }));
  }

  // Hypothèses (Groupe 5)
  const liste = el('liste-hypotheses');
  liste.replaceChildren();
  const hypotheses = data.hypotheses || [];
  if (hypotheses.length === 0) {
    liste.append(creer('li', { classe: 'vide', texte: 'Aucune hypothèse : aucune règle n\'est entièrement satisfaite par les signes sélectionnés.' }));
  }
  hypotheses.forEach((h, i) => liste.append(carteHypothese(h, i + 1)));

  // Explications (Groupe 7)
  const explications = el('liste-explications');
  explications.replaceChildren(...(data.explications || []).map((t) => creer('li', { texte: t })));

  el('json-brut').textContent = JSON.stringify(data, null, 2);
  el('titre-resultats').scrollIntoView({ behavior: 'smooth', block: 'start' });
}

function carteHypothese(h, rang) {
  const cat = CATEGORIES[h.categorie] || CATEGORIES.autres;
  const score = Number(h.score) || 0;

  const tete = creer('div', { classe: 'hypothese-tete' }, [
    creer('div', {}, [
      creer('div', { classe: 'hypothese-nom' }, [
        creer('span', { classe: 'hypothese-rang', texte: rang + '.' }),
        h.libelle || h.maladie
      ]),
      creer('div', { classe: 'hypothese-categorie', texte: cat.titre })
    ]),
    creer('div', { classe: 'hypothese-score', texte: 'score ' + score.toFixed(2) })
  ]);

  const barre = creer('span');
  barre.style.width = Math.round(score * 100) + '%';
  const jauge = creer('div', { classe: 'jauge', attributs: { role: 'img', 'aria-label': 'Score ' + score.toFixed(2) + ' sur 1' } }, [barre]);

  const faits = (h.faits_utilises || []).map((f) => libelles.get(f) || f).join(', ');
  const sources = creer('ul', { classe: 'sources' }, (h.sources || []).map(elementSource));

  const li = creer('li', { classe: 'hypothese' }, [
    tete,
    jauge,
    creer('p', {}, [creer('span', { classe: 'libelle', texte: 'Signes concordants : ' }), faits]),
    creer('p', {}, [creer('span', { classe: 'libelle', texte: 'Règle(s) activée(s) : ' }), (h.regles || [h.regle]).join(', ')]),
    creer('p', { classe: 'libelle', texte: 'Sources :' }),
    sources
  ]);
  li.style.setProperty('--couleur', cat.couleur);
  return li;
}

/* Une source peut contenir une URL : elle devient un lien cliquable */
function elementSource(source) {
  const texte = String(source);
  const m = texte.match(/https?:\/\/\S+/);
  if (!m) return creer('li', { texte: texte.replace(/_/g, ' ') });
  const avant = texte.slice(0, m.index).replace(/[\s:–-]+$/, '');
  const lien = creer('a', { texte: m[0], attributs: { href: m[0], target: '_blank', rel: 'noopener noreferrer' } });
  return creer('li', {}, avant ? [avant + ' : ', lien] : [lien]);
}

chargerFaits();
