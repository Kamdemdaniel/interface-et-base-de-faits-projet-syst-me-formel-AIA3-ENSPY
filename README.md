# Groupe 6 : interface web et serveur HTTP

Livrable du Groupe 6 : `main.pl`, `interface_web.pl` et `web/` (`index.html`, `style.css`, `script.js`).
Ce dossier est une version **assemblée et testée** : il contient aussi le moteur du G5 et les bases
des G2 et G3, copiés **sans modification**, à leur place dans l'arborescence commune du G1.

**Outil pédagogique uniquement** : il ne pose aucun diagnostic. Les scores ne sont pas des probabilités cliniques.

## Lancer l'application

Depuis ce dossier :

```
swipl main.pl
?- start_server.        % puis ouvrir http://localhost:8080/
?- stop_server.
```

Il faut ouvrir la page par `http://localhost:8080/` et non en double-cliquant sur `index.html` :
la page a besoin du serveur Prolog pour charger les signes et lancer l'analyse.

## Arborescence

```
groupe6/
├── main.pl                       G1/G6 : start_server/0, start_server/1, stop_server/0
├── interface_web.pl              G1/G6 : routes HTTP, validation, JSON
├── moteur_inference.pl           G5 (copie)
├── connaissances/
│   ├── maladies_febriles.pl      G2 (copie)
│   └── maladies_respiratoires.pl G3 (copie)
│                                 maladies_digestives.pl (G4) : non livré
└── web/
    ├── index.html                structure de la page
    ├── style.css                 présentation, adaptée aux mobiles
    └── script.js                 formulaire, appel à l'API, affichage
```

## API

| Route | Rôle |
|---|---|
| `POST /api/diagnostic` | corps `{"faits": ["fievre", "toux"]}` → réponse JSON du contrat G1 |
| `GET /api/faits` | catalogue des signes reconnus par les bases (sert à construire le formulaire) |
| `GET /` | page web |

Exemple de réponse :

```json
{
  "statut": "analyse_pedagogique",
  "avertissement": "Outil pédagogique uniquement. ...",
  "faits_recus": ["fievre", "toux", "difficulte_respiratoire"],
  "faits_non_reconnus": [],
  "hypotheses": [
    { "maladie": "pneumonie", "libelle": "Pneumonie", "categorie": "respiratoires",
      "score": 0.85, "regle": "gr3_regle_003", "regles": ["gr3_regle_003"],
      "faits_utilises": ["difficulte_respiratoire", "fievre", "toux"],
      "sources": ["splf_pneumonie_communautaire"], "justification": "..." }
  ],
  "niveau_gravite": "non_evaluee",
  "alerte": "...",
  "explications": ["..."]
}
```

Les erreurs renvoient `{"statut": "erreur", "message": ...}` avec le code 400 (JSON invalide, champ
`faits` manquant, fait hors convention), 405 (méthode autre que POST), 415 (Content-Type) ou 500.

## Choix de conception

- **Formulaire généré automatiquement** à partir des règles chargées (`GET /api/faits`) : les identifiants
  du formulaire sont exactement ceux des bases, sans risque de faute de frappe. Quand le G4 livrera
  `maladies_digestives.pl`, ses signes apparaîtront sans modifier l'interface.
- Les signes sont classés par base (fébriles, respiratoires, et « signes communs » s'ils sont utilisés par
  plusieurs bases). Seules les règles de score > 0 sont prises en compte : les règles à 0.0 du G2 sont des
  recommandations d'examens.
- **Branchement prévu pour le G7 et le G8** : si `moteur_inference` exporte `expliquer/3` ou
  `evaluer_gravite/4`, `interface_web.pl` les appelle automatiquement. Sinon, il renvoie une explication
  minimale et `"niveau_gravite": "non_evaluee"`.
- Le serveur ne fait jamais confiance au navigateur : il revérifie la convention des faits (minuscules,
  sans accents, `_`). La page n'injecte aucune donnée du serveur sous forme de HTML.

## Tests réalisés (15/12/2026)

- Les 7 routes et fichiers sont servis ; un fichier inexistant ou une tentative `../` donne 404.
- `/api/faits` renvoie 52 signes et 12 maladies.
- Cas grippal → grippe 0.8 (gr3_regle_006 et 007) ; fièvre + frissons + céphalées + sueurs → paludisme 0.8.
- 7 signes mixtes → pneumonie 0.85, paludisme 0.80, exacerbation de BPCO 0.75, bronchite aiguë.
- Liste vide ou signe isolé → aucune hypothèse, sans erreur.
- Erreurs 400, 405 et 415 vérifiées.
- Interface testée dans le navigateur en largeur ordinateur et en largeur réduite, sans erreur dans la console.
