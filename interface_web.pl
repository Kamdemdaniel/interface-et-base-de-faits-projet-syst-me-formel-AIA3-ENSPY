/*  ===================================================================
    interface_web.pl — Routes HTTP et échanges JSON  (Groupes 1 et 6)
    ===================================================================

    Rôle : recevoir les faits envoyés par la page web, vérifier leur
    format, appeler le moteur d'inférence (G5) et renvoyer la réponse
    JSON définie dans le contrat commun du Groupe 1.

    Routes :
      POST /api/diagnostic  corps {"faits": ["fievre", "toux"]}
                            -> réponse JSON du contrat G1 (voir plus bas)
      GET  /api/faits       -> catalogue des faits reconnus par les bases
                               (sert à construire le formulaire)
      GET  /                -> web/index.html
      GET  /<fichier>       -> fichiers statiques du dossier web/

    Prédicats exportés :
      api_diagnostic(+Requete)          gestionnaire de POST /api/diagnostic
      api_faits(+Requete)               gestionnaire de GET /api/faits
      construire_reponse(+Faits, -Dict) utilisable sans serveur, ex. :
          ?- construire_reponse([fievre, toux, difficulte_respiratoire], R).
      catalogue_faits(-Liste)           liste de dicts {fait, libelle, categorie}

    Dépendances :
      moteur_inference:diagnostic/2     (G5, obligatoire)
      moteur_inference:expliquer/3      (G7, utilisé s'il est présent)
      moteur_inference:evaluer_gravite/4 (G8, utilisé s'il est présent)
    Tant que G7 et G8 ne sont pas intégrés, l'interface produit une
    explication minimale (règles activées, faits, sources) et renvoie
    "niveau_gravite": "non_evaluee", comme prévu dans l'exemple du G1.

    Réponse de POST /api/diagnostic :
      { "statut": "analyse_pedagogique",
        "avertissement": "...",
        "faits_recus": ["fievre", "toux"],
        "faits_non_reconnus": [],
        "hypotheses": [ { "maladie": "pneumonie", "libelle": "Pneumonie",
                          "categorie": "respiratoires", "score": 0.85,
                          "regle": "gr3_regle_003", "regles": [...],
                          "faits_utilises": [...], "sources": [...],
                          "justification": "..." } ],
        "niveau_gravite": "non_evaluee",
        "alerte": "...",
        "explications": ["..."] }

    Erreurs (toujours en JSON {"statut": "erreur", "message": ...}) :
      400 JSON ou faits invalides, 405 méthode, 415 Content-Type,
      500 erreur interne.
    =================================================================== */

:- module(interface_web,
          [ api_diagnostic/1,
            api_faits/1,
            servir_web/1,
            construire_reponse/2,
            catalogue_faits/1
          ]).

:- encoding(utf8).
:- use_module(library(http/http_dispatch)).
:- use_module(library(http/http_json)).
:- use_module(library(http/http_files)).
:- use_module(library(apply)).
:- use_module(library(lists)).
:- use_module(library(pairs)).
:- use_module(moteur_inference).

%% Dossier web/ calculé à partir de l'emplacement de ce fichier.
:- dynamic repertoire_web/1.
:- prolog_load_context(directory, Dir),
   directory_file_path(Dir, web, Web),
   retractall(repertoire_web(_)),
   assertz(repertoire_web(Web)).

%% Routes (la plus spécifique l'emporte sur le préfixe).
:- http_handler(root(api/diagnostic), api_diagnostic, []).
:- http_handler(root(api/faits),      api_faits,      []).
:- http_handler(root(.),              servir_web,     [prefix]).

avertissement("Outil pédagogique uniquement. Ce résultat n'est pas un diagnostic médical et ne remplace pas l'avis d'un professionnel de santé.").


/* ===================================================================
   1. POST /api/diagnostic
   =================================================================== */

api_diagnostic(Requete) :-
    memberchk(method(Methode), Requete),
    (   Methode == post
    ->  catch(traiter_diagnostic(Requete), E, gerer_erreur(E))
    ;   repondre_erreur(405, "Méthode non autorisée : utilisez POST.")
    ).

traiter_diagnostic(Requete) :-
    verifier_content_type(Requete),
    lire_json(Requete, Dict),
    extraire_faits(Dict, Faits),
    construire_reponse(Faits, Reponse),
    reply_json_dict(Reponse).

verifier_content_type(Requete) :-
    (   memberchk(content_type(CT), Requete),
        sub_atom(CT, 0, _, _, 'application/json')
    ->  true
    ;   throw(erreur_api(415, "Content-Type attendu : application/json."))
    ).

lire_json(Requete, Dict) :-
    catch(http_read_json_dict(Requete, Dict, [value_string_as(string)]),
          _,
          throw(erreur_api(400, "Corps de requête JSON invalide."))).

%% extraire_faits(+Dict, -Faits) : vérifie le format {"faits": [...]}
%% et la convention commune (minuscules, sans accents, séparateur _).
extraire_faits(Dict, Faits) :-
    (   is_dict(Dict) -> true
    ;   throw(erreur_api(400, "Le corps doit être un objet JSON {\"faits\": [...]}."))
    ),
    (   get_dict(faits, Dict, Liste) -> true
    ;   throw(erreur_api(400, "Champ \"faits\" manquant."))
    ),
    (   is_list(Liste) -> true
    ;   throw(erreur_api(400, "Le champ \"faits\" doit être une liste."))
    ),
    maplist(valider_fait, Liste, Atomes),
    list_to_set(Atomes, Faits).

valider_fait(Valeur, Atome) :-
    (   ( string(Valeur) ; atom(Valeur) ),
        atom_string(Atome, Valeur),
        convention_fait(Atome)
    ->  true
    ;   format(string(Msg),
               "Fait invalide : ~q. Convention : minuscules, sans accents ni espaces, séparateur _ (ex. difficulte_respiratoire).",
               [Valeur]),
        throw(erreur_api(400, Msg))
    ).

convention_fait(Atome) :-
    atom_codes(Atome, Codes),
    Codes = [Premier|_],
    between(0'a, 0'z, Premier),
    forall(member(C, Codes),
           ( between(0'a, 0'z, C) ; between(0'0, 0'9, C) ; C == 0'_ )).


/* ===================================================================
   2. Construction de la réponse (appel du moteur G5, de G7 et de G8)
   =================================================================== */

construire_reponse(Faits, Reponse) :-
    catalogue_atomes(Connus),
    exclude([F]>>memberchk(F, Connus), Faits, NonReconnus),
    diagnostic(Faits, Hypotheses),                         % Groupe 5
    maplist(hypothese_json, Hypotheses, HypothesesJson),
    produire_explications(Faits, Hypotheses, HypothesesJson, NonReconnus,
                          Explications),                    % Groupe 7
    produire_gravite(Faits, Hypotheses, Niveau, Alerte),    % Groupe 8
    avertissement(Avert),
    Reponse = _{ statut:             "analyse_pedagogique",
                 avertissement:      Avert,
                 faits_recus:        Faits,
                 faits_non_reconnus: NonReconnus,
                 hypotheses:         HypothesesJson,
                 niveau_gravite:     Niveau,
                 alerte:             Alerte,
                 explications:       Explications }.

%% Conversion d'une hypothèse du moteur (dict G5) vers le JSON du contrat G1.
hypothese_json(H, Json) :-
    Maladie = H.maladie,
    Regles  = H.regles,
    Regles  = [Principale|_],
    Score is round(H.score * 100) / 100,
    maplist(texte, H.sources, Sources),
    libelle(Maladie, Libelle),
    categorie_hypothese(Maladie, Categorie),
    maplist(libelle, H.faits_utilises, LibFaits),
    atomic_list_concat(LibFaits, ', ', TexteFaits),
    atomic_list_concat(Regles, ', ', TexteRegles),
    format(string(Justification),
           "Règle(s) ~w activée(s) car les faits suivants sont présents : ~w.",
           [TexteRegles, TexteFaits]),
    Json = _{ maladie:        Maladie,
              libelle:        Libelle,
              categorie:      Categorie,
              score:          Score,
              regle:          Principale,
              regles:         Regles,
              faits_utilises: H.faits_utilises,
              sources:        Sources,
              justification:  Justification }.

texte(X, S) :-
    (   string(X) -> S = X
    ;   atom(X)   -> atom_string(X, S)
    ;   term_string(X, S)
    ).

%% --- Explications : module G7 s'il est intégré, sinon version minimale.
produire_explications(Faits, Hypotheses, _, _, Explications) :-
    current_predicate(moteur_inference:expliquer/3),
    catch(moteur_inference:expliquer(Faits, Hypotheses, Explications), _, fail),
    is_list(Explications), !.
produire_explications(_, _, HypothesesJson, NonReconnus, Explications) :-
    length(HypothesesJson, N),
    (   N =:= 0
    ->  E1 = ["Aucune règle des bases de connaissances n'est entièrement satisfaite par les faits saisis : chaque règle exige que TOUS ses antécédents soient présents."]
    ;   format(string(T), "~w hypothèse(s) retenue(s) par chaînage avant, classées par score décroissant (le score d'une maladie est le score le plus élevé de ses règles activées).", [N]),
        E1 = [T]
    ),
    (   NonReconnus == []
    ->  E2 = []
    ;   atomic_list_concat(NonReconnus, ', ', TNR),
        format(string(T2), "Faits non utilisés par les bases actuelles : ~w.", [TNR]),
        E2 = [T2]
    ),
    E3 = ["Les scores sont des poids heuristiques fixés par les groupes 2, 3 et 4 : ce ne sont pas des probabilités cliniques."],
    append([E1, E2, E3], Explications).

%% --- Gravité : module G8 s'il est intégré, sinon "non_evaluee".
produire_gravite(Faits, Hypotheses, Niveau, Alerte) :-
    current_predicate(moteur_inference:evaluer_gravite/4),
    catch(moteur_inference:evaluer_gravite(Faits, Hypotheses, Niveau, Alerte), _, fail), !.
produire_gravite(_, _, "non_evaluee",
    "Évaluation de la gravité non disponible (module du Groupe 8 non encore intégré). En cas de signe inquiétant, consultez sans attendre un professionnel de santé.").


/* ===================================================================
   3. Catalogue des faits (construit à partir des bases chargées)
   =================================================================== */

%% Seuls les faits des règles de score > 0 sont proposés : les règles à
%% score 0.0 de la base G2 sont des recommandations d'examens.
regle_utilisable(Id, Hyp, Ants) :-
    moteur_inference:regle(Id, Hyp, Ants, Score, _),
    number(Score), Score > 0.

catalogue_atomes(Faits) :-
    (   setof(F, Id^H^A^(regle_utilisable(Id, H, A), member(F, A)), Faits)
    ->  true
    ;   Faits = []
    ).

catalogue_faits(Liste) :-
    catalogue_atomes(Faits),
    maplist(entree_catalogue, Faits, Liste).

entree_catalogue(F, _{fait: F, libelle: L, categorie: C}) :-
    libelle(F, L),
    categorie_fait(F, C).

%% Catégorie d'un fait : base(s) dont les règles l'utilisent.
categorie_fait(F, Categorie) :-
    setof(G, Id^H^A^(regle_utilisable(Id, H, A), memberchk(F, A), groupe_regle(Id, G)), Groupes),
    (   Groupes = [Seul] -> Categorie = Seul ; Categorie = communs ).

categorie_hypothese(H, Categorie) :-
    (   setof(G, Id^A^(regle_utilisable(Id, H, A), groupe_regle(Id, G)), [Categorie|_])
    ->  true
    ;   Categorie = autres
    ).

groupe_regle(Id, Groupe) :-
    (   sub_atom(Id, 0, _, _, gr2_) -> Groupe = febriles
    ;   sub_atom(Id, 0, _, _, gr3_) -> Groupe = respiratoires
    ;   sub_atom(Id, 0, _, _, gr4_) -> Groupe = digestives
    ;   Groupe = autres
    ).

api_faits(_Requete) :-
    catalogue_faits(Faits),
    findall(_{maladie: H, libelle: L, categorie: C},
            ( setof(H0, I^A^regle_utilisable(I, H0, A), Hs), member(H, Hs),
              libelle(H, L), categorie_hypothese(H, C) ),
            Maladies),
    reply_json_dict(_{statut: "ok", faits: Faits, maladies: Maladies}).


/* ===================================================================
   4. Libellés lisibles (affichage uniquement : les identifiants
      échangés restent ceux de la convention commune)
   =================================================================== */

libelle(Atome, Libelle) :-
    (   libelle_special(Atome, L)
    ->  atom_string(L, Libelle)
    ;   atomic_list_concat(Mots, '_', Atome),
        maplist(mot_affiche, Mots, Affiches),
        atomic_list_concat(Affiches, ' ', Phrase),
        majuscule_initiale(Phrase, Libelle)
    ).

majuscule_initiale(Phrase, Libelle) :-
    sub_atom(Phrase, 0, 1, Apres, Premier),
    sub_atom(Phrase, 1, Apres, 0, Reste),
    upcase_atom(Premier, Maj),
    atomic_list_concat([Maj, Reste], A),
    atom_string(A, Libelle).

mot_affiche(Mot, Affiche) :- ( accent(Mot, A) -> Affiche = A ; Affiche = Mot ).

libelle_special(covid_19,                  'COVID-19').
libelle_special(bpco_exacerbation,         'Exacerbation de BPCO').
libelle_special(douleurs_retro_orbitaires, 'Douleurs rétro-orbitaires (derrière les yeux)').
libelle_special(nez_bouche,                'Nez bouché').
libelle_special(leucopenie,                'Leucopénie (résultat d''analyse sanguine)').
libelle_special(thrombopenie,              'Thrombopénie (résultat d''analyse sanguine)').
libelle_special(raideur_nuque,             'Raideur de la nuque').
libelle_special(perte_poids,               'Perte de poids').
libelle_special(perte_appetit,             'Perte d''appétit').

accent(fievre, 'fièvre').            accent(cephalees, 'céphalées').
accent(debut, 'début').              accent(difficulte, 'difficulté').
accent(eruption, 'éruption').        accent(cutanee, 'cutanée').
accent(ecoulement, 'écoulement').    accent(eternuements, 'éternuements').
accent(nausees, 'nausées').          accent(paleur, 'pâleur').
accent(elevee, 'élevée').            accent(prolongee, 'prolongée').
accent(seche, 'sèche').              accent(foncees, 'foncées').
accent(aigue, 'aiguë').              accent(typhoide, 'typhoïde').
accent(meningite, 'méningite').      accent(mononucleose, 'mononucléose').
accent(pyelonephrite, 'pyélonéphrite').
accent(diarrhee, 'diarrhée').


/* ===================================================================
   5. Gestion des erreurs
   =================================================================== */

gerer_erreur(erreur_api(Code, Msg)) :- !,
    repondre_erreur(Code, Msg).
gerer_erreur(E) :-
    print_message(error, E),
    repondre_erreur(500, "Erreur interne du serveur lors de l'analyse.").

repondre_erreur(Code, Msg) :-
    avertissement(Avert),
    reply_json_dict(_{ statut: "erreur", avertissement: Avert, message: Msg },
                    [status(Code)]).


/* ===================================================================
   6. Fichiers statiques (dossier web/)
   =================================================================== */

servir_web(Requete) :-
    repertoire_web(Dir),
    memberchk(path(Chemin), Requete),
    (   Chemin == '/'
    ->  directory_file_path(Dir, 'index.html', Index),
        http_reply_file(Index, [unsafe(true)], Requete)
    ;   % Les fichiers sont envoyés par une exception http_reply(...) qu'il
        % faut laisser passer ; seule une vraie erreur (ex. chemin « ../ »
        % refusé) est transformée en 404.
        catch(http_reply_from_files(Dir, [], Requete), E,
              ( E = error(_, _) -> fail ; throw(E) ))
    ->  true
    ;   http_404([], Requete)
    ).
