# Copy to ~/Library/Application Support/MSI Remote/settings.zsh.
# Use the account configured in GNOME Remote Desktop.
MSI_RDP_USER=''
# Enter the actual server certificate's 64-digit SHA-256 fingerprint, without colons.
MSI_RDP_FINGERPRINT=''
# Replace this with the Ubuntu computer's local hostname. The launcher resolves
# it on each connection and reconnect, then falls back to the codex-msi alias.
MSI_LAN_HOSTS=(your-ubuntu-host.local)
