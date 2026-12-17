#!/bin/bash
# deploy.sh - déploiement de l'API sur le VPS (à lancer sur le serveur)
# Usage : bash deploy.sh
set -euo pipefail

BRANCH="main"
HEALTH_URL="http://127.0.0.1:7700/categories"
HEALTH_RETRIES=20
HEALTH_DELAY=3

log() { echo "[$(date '+%H:%M:%S')] $*"; }
die() { echo "[ERREUR] $*" >&2; exit 1; }

# Tout le script est dans une fonction appelée tout à la fin.
# Avec une fonction, bash a déjà tout lu avant de l'exécuter, et le "exit" final l'empêche de lire la suite.
deploy_main() {
  cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"

  log "1/6 Vérifications préalables"
  [ -f .env ] || die ".env introuvable dans $(pwd). Crée-le avec : cp .env.example .env, puis renseigne les secrets."
  command -v docker >/dev/null || die "docker n'est pas installé."
  docker compose version >/dev/null 2>&1 || die "le plugin 'docker compose' n'est pas installé."
  command -v curl >/dev/null || die "curl n'est pas installé."

  log "2/6 Mise à jour du code (branche $BRANCH)"
  # Refuse de continuer si des fichiers suivis par Git ont été modifiés à la main
  if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
    git status --short --untracked-files=no >&2
    die "modifications locales non commitées : déploiement annulé pour ne rien écraser."
  fi
  git checkout "$BRANCH"
  git pull --ff-only origin "$BRANCH"

  log "3/6 Build et relance des services de ce projet"
  docker compose up -d --build --remove-orphans

  log "4/6 Recréation du conteneur nginx"
  docker compose up -d --force-recreate --no-deps nginx

  log "5/6 Vérification de l'application ($HEALTH_URL)"
  local ok=0 i
  for i in $(seq 1 "$HEALTH_RETRIES"); do
    if curl -fs --max-time 5 -o /dev/null "$HEALTH_URL"; then
      log "OK : l'application répond (tentative $i/$HEALTH_RETRIES)"
      ok=1
      break
    fi
    log "pas encore prête ($i/$HEALTH_RETRIES), nouvelle tentative dans ${HEALTH_DELAY}s"
    sleep "$HEALTH_DELAY"
  done
  if [ "$ok" -ne 1 ]; then
    echo "--- État des conteneurs ---" >&2
    docker compose ps >&2
    echo "--- Derniers logs (api, nginx) ---" >&2
    docker compose logs --tail=50 api nginx >&2
    die "l'application ne répond pas sur $HEALTH_URL après $((HEALTH_RETRIES * HEALTH_DELAY))s."
  fi

  log "6/6 Nettoyage des images orphelines (volumes conservés)"
  docker image prune -f

  log "Déploiement terminé avec succès."
}

deploy_main "$@"
exit 0
