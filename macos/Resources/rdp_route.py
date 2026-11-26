import json,os,subprocess
from gi.repository import Gio,GLib
try:
 sessions=json.loads(subprocess.check_output(['loginctl','list-sessions','--json=short'],text=True,timeout=3))
 local=any(s.get('uid')==os.getuid() and s.get('seat') and s.get('class')=='user' for s in sessions)
 bus=Gio.bus_get_sync(Gio.BusType.SESSION,None)
 owner=bus.call_sync('org.freedesktop.DBus','/org/freedesktop/DBus','org.freedesktop.DBus','NameHasOwner',GLib.Variant('(s)',('org.gnome.Mutter.DisplayConfig',)),None,Gio.DBusCallFlags.NONE,2000,None).unpack()[0]
 if local and owner:print('desktop')
 elif local:print('waiting') # Let a crashed local login finish closing before opening GDM.
 elif subprocess.run(['systemctl','is-active','--quiet','gnome-remote-desktop.service'],timeout=3).returncode==0:print('login')
 else:print('waiting')
except (GLib.Error,subprocess.SubprocessError,OSError,ValueError):print('waiting')
