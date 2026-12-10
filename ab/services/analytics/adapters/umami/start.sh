#!/bin/sh
set -eu
APP_SECRET=$(cat /run/secrets/appSecret)
DATABASE_URL=$(cat /run/secrets/databaseUrl)
export APP_SECRET DATABASE_URL
exec sh "$@"
