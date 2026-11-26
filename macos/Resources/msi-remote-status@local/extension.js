import Clutter from 'gi://Clutter';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import St from 'gi://St';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';

export default class RemoteStatus extends Extension {
    enable() {
        this._panels = [];
        this._signature = '';
        this._statePath = `${GLib.get_user_runtime_dir()}/msi-remote-status.json`;
        this._monitorSignal = Main.layoutManager.connect('monitors-changed', () => this._sync());
        this._timer = GLib.timeout_add_seconds(GLib.PRIORITY_DEFAULT, 1, () => {
            this._sync();
            return GLib.SOURCE_CONTINUE;
        });
        this._sync();
    }

    _clear() {
        for (const {actor} of this._panels) {
            Main.layoutManager.removeChrome(actor);
            actor.destroy();
        }
        this._panels = [];
    }

    _sync() {
        let state;
        try {
            const [ok, contents] = GLib.file_get_contents(this._statePath);
            if (ok) state = JSON.parse(new TextDecoder().decode(contents));
        } catch (_) { /* No remote session is active. */ }
        this._remoteIndex = state ? global.backend.get_monitor_manager().get_monitor_for_connector(state.connector) : -1;
        this._active = this._remoteIndex >= 0;
        const targets = this._active ? Main.layoutManager.monitors.filter(m => state.preview || m.index !== this._remoteIndex) : [];
        const signature = JSON.stringify(targets.map(m => [m.index, m.x, m.y, m.width, m.height]));
        if (signature !== this._signature) {
            this._signature = signature;
            this._clear();
            for (const monitor of targets) {
                const actor = new St.Widget({
                    x: monitor.x, y: monitor.y, width: monitor.width, height: monitor.height,
                    reactive: true, layout_manager: new Clutter.BinLayout(),
                    style: 'background-color: #000000;',
                });
                const box = new St.BoxLayout({vertical: true, x_align: Clutter.ActorAlign.CENTER, y_align: Clutter.ActorAlign.CENTER, style: 'spacing: 28px;'});
                for (const [text, style] of [
                    ['●  REMOTE SESSION ACTIVE', 'font-size: 22px; color: #86efac;'],
                    ['Controlled from MacBook', 'font-size: 46px; font-weight: bold; color: #f8fafc;'],
                    ['Your Ubuntu desktop is open on the Mac.', 'font-size: 25px; color: #cbd5e1;'],
                    ['Close MSI Remote on the Mac to return to these displays.', 'font-size: 22px; color: #94a3b8;'],
                ]) box.add_child(new St.Label({text, x_align: Clutter.ActorAlign.CENTER, style}));
                const clock = new St.Label({x_align: Clutter.ActorAlign.CENTER, style: 'font-family: monospace; font-size: 30px; color: #94a3b8; padding-top: 24px;'});
                box.add_child(clock); actor.add_child(box);
                Main.layoutManager.addTopChrome(actor);
                this._panels.push({actor, clock});
            }
            console.log(`[MSI Remote Status] Showing ${this._panels.length} panels; remote monitor ${this._remoteIndex}`);
        }
        GLib.file_set_contents(`${GLib.get_user_runtime_dir()}/msi-remote-status-ready.json`, JSON.stringify({panels: this._panels.length, remote: this._remoteIndex, timestamp: Date.now()}));
        const time = GLib.DateTime.new_now_local().format('%H:%M:%S');
        for (const {clock} of this._panels) clock.text = time;
    }

    disable() {
        if (this._timer) GLib.source_remove(this._timer);
        if (this._monitorSignal) Main.layoutManager.disconnect(this._monitorSignal);
        this._active = false;
        this._clear();
        this._signature = '';
    }
}
