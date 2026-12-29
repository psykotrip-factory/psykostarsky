# Socle agent de PsykoStarsky

Cette branche ajoute le paquet Swift `Core/AgentRuntime`, première brique pour donner à PsykoStarsky les mêmes facultés que Twin sans refaire le modèle.

## Contenu

- `AgentTool` / `ToolRegistry` : contrat pour exposer des outils (mail, calendrier, HTTP, contrôle du téléphone, etc.) avec un nom, un résumé, des paramètres et un résultat texte. Le registre est un acteur Swift, donc sûr en concurrence.
- Outils intégrés : `clock.now` (date courante), `memory` (mémoriser, chercher, oublier) et `scheduler` (planifier, lister, annuler, tâches dues). Ils sont enregistrés par défaut et peuvent être désactivés avec `includeBuiltInTools: false`.
- `AgentMemoryStore` : mémoire persistante JSON, avec création/mise à jour, suppression et recherche lexicale simple. Aucune clé ni aucun secret ne doit y être stocké.
- `AgentTaskScheduler` : file de tâches persistantes, avec échéance, récurrence (`once`, `hourly`, `daily`, `weekly`) et marquage d’exécution.
- `AgentContextSnapshot` et `AgentContextPrompt` : assemblent outils disponibles, mémoires pertinentes et tâches dues, puis les formatent en texte compact pour le prompt.
- `AgentRuntime` : assemble le registre, la mémoire, le planificateur et les outils intégrés.

## Ce qui reste à brancher dans l’app

1. Enregistrer les connecteurs réels (Gmail, GitHub, Obsidian, HTTP, etc.) comme `AgentTool` ; l’authentification doit rester dans le Trousseau iOS/macOS.
2. Ajouter un adaptateur entre `AgentContextSnapshot` et le modèle d’action utilisé par `SessionController`.
3. Brancher `BGTaskScheduler` sur `AgentTaskScheduler.due(at:)` pour les tâches de fond.
4. Remplacer la recherche lexicale par des embeddings si le volume de mémoire augmente.

Le paquet est ajouté à `project.yml` et testé par la CI existante des paquets `Core/*`. Aucun changement direct sur `main`.

## Contraintes produit

- Réponses en direct (streaming token par token) sans attendre la fin de la génération.
- Disponible sur iPhone, iPad et Mac ; le code doit rester compatible iOS et macOS et éviter les dépendances spécifiques à une seule plateforme.
- Priorité à la vitesse : peu d’allers-retours, outils appelés directement, cache local et modèles rapides quand c’est possible.
- Computer use intégré : pilotage d’applications et de pages via un canal de contrôle direct, avec confirmation pour les actions risquées.
- Les secrets restent dans le Trousseau iOS/macOS et les connecteurs doivent fonctionner aussi bien sur mobile que sur Mac.
