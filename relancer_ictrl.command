#!/usr/bin/env bash
set -u

DEVICE_ID="${ICTRL_DEVICE_ID:-YOUR_IPAD_CORE_DEVICE_ID}"
BUNDLE_ID="${ICTRL_BUNDLE_ID:-com.yourname.stardive.ictrl.uitests.xctrunner}"
TODAY="$(date +%Y-%m-%d)"
TMP_LOG="$(mktemp -t ictrl-check.XXXXXX.log)"
trap 'rm -f "$TMP_LOG"' EXIT

echo "=== Relance iCTRL sur l'iPad Pro ==="
echo "Appareil : $DEVICE_ID"
echo "Note : pensez à re-signer avant expiration du profil Apple (7 jours en compte gratuit)."
echo

launch_once() {
  perl -e 'alarm 22; exec @ARGV' xcrun devicectl device process launch \
    --device "$DEVICE_ID" "$BUNDLE_ID" 2>&1
}

if [ "${1:-}" = "--restart" ]; then
  echo "Arrêt forcé de l'instance existante (si présente)..."
  perl -e 'alarm 22; exec @ARGV' xcrun devicectl device process launch \
    --device "$DEVICE_ID" --terminate-existing "$BUNDLE_ID" 2>&1 || true
else
  if ! launch_once; then
    echo "Nouvelle tentative (micro-coupure Wi-Fi possible)..."
    sleep 2
    if ! launch_once; then
      echo
      echo "ERREUR : impossible de lancer iCTRL. Vérifie que l'iPad est déverrouillé, sur le même Wi-Fi (ou branché en USB-C)."
      if [ -t 0 ] && [ "${NO_PAUSE:-0}" != "1" ]; then
        read -r -p "Appuie sur Entrée pour fermer..." _
      fi
      exit 1
    fi
  fi
fi

sleep 4
echo
echo "=== Processus iCTRL / Stardive ==="
PROCS="$(perl -e 'alarm 18; exec @ARGV' xcrun devicectl device info processes --device "$DEVICE_ID" 2>&1 | grep -iE 'ictrl|stardive' || true)"
if [ -n "$PROCS" ]; then
  echo "$PROCS"
else
  echo "ATTENTION : iCTRL n'apparaît pas dans les processus."
fi

echo
echo "=== Dernières lignes du log ($TODAY) ==="
if perl -e 'alarm 18; exec @ARGV' xcrun devicectl device copy from \
  --device "$DEVICE_ID" \
  --domain-type appDataContainer \
  --domain-identifier "$BUNDLE_ID" \
  --source "Library/Logs/iCTRL/ictrl-$TODAY.log" \
  --destination "$TMP_LOG" >/dev/null 2>&1; then
  tail -n 12 "$TMP_LOG"
else
  echo "(log du jour pas encore disponible ou copie impossible)"
fi

echo
echo "Astuce iPad : ictrl:// est aussi enregistré (tu peux créer un Raccourci Apple « Ouvrir l'URL : ictrl:// »)."
echo "Si le log affiche « a system prompt covers the runner », déverrouille l'iPad et ferme la fenêtre affichée."

if [ -t 0 ] && [ "${NO_PAUSE:-0}" != "1" ] && [ "${1:-}" != "--no-pause" ]; then
  echo
  read -r -p "Appuie sur Entrée pour fermer..." _
fi
