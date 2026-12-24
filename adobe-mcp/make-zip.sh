#!/bin/bash
# Builds Adobe-Link.zip (for customers) from this folder.
set -e
cd "$(dirname "$0")"
rm -rf build && mkdir -p "build/Adobe Link"
cp -R AdobeLink.lrplugin server INSTALL.md "Install Adobe Link.command" "Uninstall Adobe Link.command" "build/Adobe Link/"
chmod +x "build/Adobe Link/"*.command
(cd build && zip -qr -X ../Adobe-Link.zip "Adobe Link")
rm -rf build
echo "Adobe-Link.zip"
