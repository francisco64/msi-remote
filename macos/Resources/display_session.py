import json,os,sys,time,subprocess
from pathlib import Path
from gi.repository import Gio,GLib
mode,token=sys.argv[1:]
assert token.startswith('msi-desktop.') and all(c.isalnum() or c in '.-' for c in token)
statefile=Path('/run/user')/str(os.getuid())/(token+'.json')
extension='live-wallpapers-multimonitor@local'
status_extension='msi-remote-status@local'
icons_extension='ding@rastersoft.com'
def restore_icons(saved):
 if saved.get('desktop_icons_enabled',False):
  subprocess.run(['gnome-extensions','enable',icons_extension],check=False,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
status_path=Path('/run/user')/str(os.getuid())/'msi-remote-status.json'
ready_path=status_path.with_name('msi-remote-status-ready.json')
power_unit='msi-display-power-'+token
bus=Gio.bus_get_sync(Gio.BusType.SESSION,None)
dest='org.gnome.Mutter.DisplayConfig';path='/org/gnome/Mutter/DisplayConfig'
def current():
 return bus.call_sync(dest,path,dest,'GetCurrentState',None,None,Gio.DBusCallFlags.NONE,-1,None).unpack()
def physical_connectors_for_restore():
 deadline=time.monotonic()+5
 while True:
  monitors=current()[1]
  if not any(m[0][1]=='MetaVendor' for m in monitors):
   return {m[0][0] for m in monitors}
  if time.monotonic()>=deadline:
   raise RuntimeError('Remote display is still detaching; kept the saved physical layout for retry')
  time.sleep(.25)
def apply(configs):
 primary=next((i for i,c in enumerate(configs) if c[4]),0)
 configs=[(*c[:4],i==primary,c[5]) for i,c in enumerate(configs)]
 state=current()
 args=GLib.Variant('(uua(iiduba(ssa{sv}))a{sv})',(state[0],1,configs,{'layout-mode':GLib.Variant('u',state[3]['layout-mode'])}))
 bus.call_sync(dest,path,dest,'ApplyMonitorsConfig',args,None,Gio.DBusCallFlags.NONE,-1,None)
if mode=='prepare':
 # An outage can prevent the previous client from restoring its physical outputs.
 stale=sorted((p for p in statefile.parent.glob('msi-desktop.*.json') if p!=statefile),key=lambda p:p.stat().st_mtime)
 if stale:
  old=json.loads(stale[-1].read_text())
  connected=physical_connectors_for_restore()
  recovery=[c for c in old['monitors'] if all(m[0] in connected for m in c[5])]
  assert recovery,'Saved physical displays are unavailable; keep recovery state for retry'
  for previous in stale:
   subprocess.run(['systemctl','--user','stop','msi-display-power-'+previous.stem],check=False,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
  if status_path.exists():status_path.unlink()
  apply(recovery)
  if old['wallpaper_enabled']:
   settings=Gio.Settings.new('org.gnome.shell');enabled=settings.get_strv('enabled-extensions')
   if extension not in enabled:settings.set_strv('enabled-extensions',enabled+[extension])
   Gio.Settings.sync()
  restore_icons(old)
  for previous in stale:previous.unlink()
  print('Recovered display configuration after interrupted connection')
 state=current(); modes={m[0][0]:next((x[0] for x in m[1] if x[6].get('is-current')),None) for m in state[1] if m[0][1]!='MetaVendor'}
 configs=[]
 for x,y,scale,transform,primary,ids,props in state[2]:
  connectors=[i[0] for i in ids if i[0] in modes and modes[i[0]]]
  if connectors:configs.append([x,y,scale,transform,primary,[[c,modes[c],{}] for c in connectors]])
 assert configs,'No physical display configuration to restore'
 if not any(c[4] for c in configs):configs[0][4]=True
 enabled=subprocess.check_output(['gsettings','get','org.gnome.shell','enabled-extensions'],text=True)
 statefile.write_text(json.dumps({'monitors':configs,'wallpaper_enabled':extension in enabled,'desktop_icons_enabled':icons_extension in enabled}));statefile.chmod(0o600)
 print('Saved physical display configuration')
elif mode in ('activate','resume'):
 # RDP may take longer than 15 seconds to return after an interruption.
 for attempt in range(1200):
  state=current();virtual=[m for m in state[1] if m[0][1]=='MetaVendor']
  if len(virtual)==1:break
  time.sleep(.25)
 assert len(virtual)==1,'Remote display did not appear'
 monitor=virtual[0]; active=next(x for x in monitor[1] if x[6].get('is-current'))
 saved=json.loads(statefile.read_text())
 if saved.get('desktop_icons_enabled',False):subprocess.run(['gnome-extensions','disable',icons_extension],check=True)
 if mode=='resume':subprocess.run(['systemctl','--user','stop',power_unit],check=False,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
 # Keep the same 1440-point desktop while rendering fewer pixels.
 remote_scale=min(active[5],key=lambda value:abs(value-active[1]/1440.0))
 if saved['wallpaper_enabled']:subprocess.run(['gnome-extensions','disable',extension],check=True)
 apply([(0,0,remote_scale,0,True,[(monitor[0][0],active[0],{})])])
 if mode=='activate':
  # GNOME discovers new extensions at login. Keep the established layout until then.
  registered=subprocess.run(['gnome-extensions','info',status_extension],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL).returncode==0
  try:
   if not registered:raise RuntimeError('Status integration is not loaded')
   # Restore the physical outputs for status panels, with the remote display primary.
   configs=[(0,0,remote_scale,0,True,[(monitor[0][0],active[0],{})])]
   x=round(active[1]/remote_scale)
   available={m[0][0] for m in current()[1]}
   for original in saved['monitors']:
    members=[m for m in original[5] if m[0] in available]
    if not members:continue
    config=(x,0,original[2],original[3],False,members)
    configs.append(config)
    physical_mode=next(mode for m in current()[1] if m[0][0]==members[0][0] for mode in m[1] if mode[0]==members[0][1])
    x+=round(physical_mode[1]/original[2])
   status_path.write_text(json.dumps({'connector':monitor[0][0]}));status_path.chmod(0o600)
   subprocess.run(['gnome-extensions','enable',status_extension],check=True)
   info=subprocess.check_output(['gnome-extensions','info',status_extension],text=True,env={**os.environ,'LC_ALL':'C'})
   if 'State: ACTIVE' not in info:raise RuntimeError('Physical-screen notice is not active')
   if ready_path.exists():ready_path.unlink()
   apply(configs)
   for _ in range(30):
    if ready_path.exists():
     ready=json.loads(ready_path.read_text())
     if ready['panels']==len(configs)-1 and ready['remote']>=0:break
    time.sleep(.1)
   else:raise RuntimeError('Physical-screen notices did not render')
   print('Activated remote display:',active[1],active[2],'at',round(remote_scale*100),'percent scaling; physical status panels enabled')
  except Exception as error:
   if status_path.exists():status_path.unlink()
   apply([(0,0,remote_scale,0,True,[(monitor[0][0],active[0],{})])])
   print('Kept working remote display; physical-screen notice unavailable:',error)
 else:
  if status_path.exists():status_path.unlink()
  print('Resumed remote display without waking physical monitors')
 subprocess.run(['systemd-run','--user','--collect','--unit='+power_unit,'/usr/bin/python3',str(Path.home()/'.local/share/msi-remote/display_power.py'),token,'0' if mode=='resume' else '15'],check=True)
 print('Both physical displays will enter standby after 15 seconds')
elif mode=='restore':
 subprocess.run(['systemctl','--user','stop',power_unit],check=False,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
 try:
  bus.call_sync(dest,path,'org.freedesktop.DBus.Properties','Set',GLib.Variant('(ssv)',(dest,'PowerSaveMode',GLib.Variant('i',0))),None,Gio.DBusCallFlags.NONE,5000,None)
 except GLib.Error:pass # The compositor may already have exited.
 if status_path.exists():status_path.unlink()
 if statefile.exists():
  saved=json.loads(statefile.read_text())
  connected=physical_connectors_for_restore()
  configs=[c for c in saved['monitors'] if all(m[0] in connected for m in c[5])]
  if not configs:raise RuntimeError('Saved physical displays are unavailable; kept the layout for retry')
  if not any(c[4] for c in configs):configs[0][4]=True
  apply(configs)
  if saved['wallpaper_enabled']:
   settings=Gio.Settings.new('org.gnome.shell')
   enabled=settings.get_strv('enabled-extensions')
   if extension not in enabled:settings.set_strv('enabled-extensions',enabled+[extension])
   Gio.Settings.sync()
  restore_icons(saved)
  statefile.unlink()
  print('Restored physical displays and wallpaper')
else:raise ValueError('Unknown display action')
