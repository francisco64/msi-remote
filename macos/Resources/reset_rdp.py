# Close the abandoned RDP session before allowing another virtual monitor to be created.
import subprocess,time
from gi.repository import Gio,GLib
bus=Gio.bus_get_sync(Gio.BusType.SESSION,None)
subprocess.run(['systemctl','--user','restart','gnome-remote-desktop.service'],check=True,timeout=10)
for attempt in range(80):
 state=bus.call_sync('org.gnome.Mutter.DisplayConfig','/org/gnome/Mutter/DisplayConfig','org.gnome.Mutter.DisplayConfig','GetCurrentState',None,None,Gio.DBusCallFlags.NONE,2000,None).unpack()
 if not any(m[0][1]=='MetaVendor' for m in state[1]):
  print('Previous RDP virtual monitor removed; safe to reconnect',flush=True)
  break
 time.sleep(.125)
else:raise RuntimeError('Previous virtual display is still present; defer new connection')
