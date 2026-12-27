#!/bin/bash
DIR=$(cd "$(dirname "$0")" && pwd)
exec bash "$DIR/install.sh" uninstall "$@"
