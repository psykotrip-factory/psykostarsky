# Note de revue Twin — 29/12/2026

**Branche :** `twin/hardening-ci-2026-12-29`  
**Base :** `main` @ `2beba0e384a960d8248aa180ed8fdda783a34b1f`  
**Portée :** aucune modification directe de `main`.

## Changements proposés

- **Versions alignées** : `MARKETING_VERSION` passe de `0.1.0` à `1.0.0` (dernière release publiée) et le build passe à `8`. Le badge du README lit désormais la dernière release GitHub au lieu d'une version codée en dur.
- **CI GitHub Actions** : nouveau workflow `.github/workflows/ci.yml` avec deux jobs :
  - tests des cinq paquets Swift (`Core/*`) + vérification syntaxique Python/Bash ;
  - génération XcodeGen, téléchargement vérifié de `llama.xcframework`, build et tests unitaires de l'app sur simulateur iPhone.
- **Pont local sécurisé** : `tools/stardive_local_bridge.py` écoute sur `127.0.0.1` par défaut. Le mode Wi-Fi/Tailscale nécessite `--lan` et un jeton Bearer (`PSYKO_BRIDGE_TOKEN`, `--token`, ou jeton aléatoire affiché au démarrage). Le jeton est validé localement et n'est jamais transmis au serveur modèle. Le CORS ouvert a été retiré.
- **App** : ajout du stockage du jeton du pont dans le Trousseau (`SecretStore.Name.localBridge`) et champ `Token du pont local` dans Action Model → Local Server. Le mode local envoie ce jeton dans l'en-tête `Authorization`.
- **Obsidian** : les requêtes `search` et `read` utilisent maintenant `URLComponents` / `URLQueryItem` au lieu de concaténer les paramètres encodés. Les caractères `&`, `=`, `+` et `#` sont correctement échappés.
- **llama.cpp** : `tools/fetch_llama.sh` vérifie le SHA-256 officiel de l'archive `b13683` avant décompression. Pour changer de tag, il faut fournir `LLAMA_CPP_SHA256`.

## Vérification

La CI de la branche doit confirmer les tests et le build. Cette branche n'est pas fusionnée dans `main`.
