import json,os,signal,sys,time
from pathlib import Path
from gi.repository import Gio,GLib
session=sys.argv[1]
assert session.startswith('msi-desktop.') and all(c.isalnum() or c in '.-' for c in session)
state=Path('/run/user')/str(os.getuid())/(session+'.json')
def event(message):print(time.strftime('%Y-%m-%dT%H:%M:%SZ',time.gmtime())+' '+message,flush=True)
bus=Gio.bus_get_sync(Gio.BusType.SESSION,None)
name='org.gnome.Mutter.DisplayConfig';path='/org/gnome/Mutter/DisplayConfig'
def power(value):
 bus.call_sync(name,path,'org.freedesktop.DBus.Properties','Set',GLib.Variant('(ssv)',(name,'PowerSaveMode',GLib.Variant('i',value))),None,Gio.DBusCallFlags.NONE,5000,None)
def stop(*_):raise SystemExit()
signal.signal(signal.SIGTERM,stop);signal.signal(signal.SIGINT,stop)
remote_lost=False
try:
 event('SESSION_POWER_START '+session)
 # Keep the computer awake while allowing its physical displays to sleep.
 cookie=bus.call_sync('org.gnome.SessionManager','/org/gnome/SessionManager','org.gnome.SessionManager','Inhibit',GLib.Variant('(susu)',('MSI Remote',0,'Remote desktop session is active',12)),None,Gio.DBusCallFlags.NONE,5000,None).unpack()[0]
 event('SYSTEM_SLEEP_INHIBITED cookie='+str(cookie))
 time.sleep(float(sys.argv[2]) if len(sys.argv)>2 else 15)
 while state.exists():
  display=bus.call_sync(name,path,name,'GetCurrentState',None,None,Gio.DBusCallFlags.NONE,5000,None).unpack()
  virtual=next((m for m in display[1] if m[0][1]=='MetaVendor'),None)
  if virtual is None:
   remote_lost=True
   break
  connector=virtual[0][0]
  logical=display[2]
  # Mutter can restore its saved physical layout after RDP has finished reconnecting.
  correct=len(logical)==1 and logical[0][0:2]==(0,0) and logical[0][4] and len(logical[0][5])==1 and logical[0][5][0][0]==connector
  if not correct:
   active=next(m for m in virtual[1] if m[6].get('is-current'))
   previous=next((m for m in logical if any(i[0]==connector for i in m[5])),None)
   scale=min(active[5],key=lambda value:abs(value-(previous[2] if previous else 2.0)))
   configs=[(0,0,scale,0,True,[(connector,active[0],{})])]
   args=GLib.Variant('(uua(iiduba(ssa{sv}))a{sv})',(display[0],1,configs,{'layout-mode':GLib.Variant('u',display[3]['layout-mode'])}))
   try:
    bus.call_sync(name,path,name,'ApplyMonitorsConfig',args,None,Gio.DBusCallFlags.NONE,5000,None)
    event('LAYOUT repaired remote-only; physical displays disabled')
   except GLib.Error as error:
    event('LAYOUT transition deferred; continuing display standby: '+str(error))
  current=bus.call_sync(name,path,'org.freedesktop.DBus.Properties','Get',GLib.Variant('(ss)',(name,'PowerSaveMode')),None,Gio.DBusCallFlags.NONE,5000,None).unpack()[0]
  if current!=3:
   power(3)
   event('DISPLAY_POWER standby')
  time.sleep(3)
finally:
 event('SESSION_POWER_STOP')
 if remote_lost:
  try:
   display=bus.call_sync(name,path,name,'GetCurrentState',None,None,Gio.DBusCallFlags.NONE,5000,None).unpack()
   connected={m[0][0] for m in display[1]}
   configs=[c for c in json.loads(state.read_text())['monitors'] if all(m[0] in connected for m in c[5])]
   if configs:
    args=GLib.Variant('(uua(iiduba(ssa{sv}))a{sv})',(display[0],1,configs,{'layout-mode':GLib.Variant('u',display[3]['layout-mode'])}))
    bus.call_sync(name,path,name,'ApplyMonitorsConfig',args,None,Gio.DBusCallFlags.NONE,5000,None)
    event('REMOTE_LOST physical display layout restored')
  except (GLib.Error,OSError,ValueError) as error:event('DISPLAY_RESTORE_FAILED '+str(error))
 try:power(0)
 except GLib.Error:pass
