// core.js — BrightGauge for GNOME (shared by the GNOME 42 and GNOME 45+ versions)
//
// This file imports nothing. GNOME libraries are passed in as `deps`, so the same code runs in
// the old extension format (GNOME 42–44, imports.*) and the new one (GNOME 45+, ES modules).
// install.sh appends an `export` line for GNOME 45+.
//
// External monitor: ddcutil (DDC/CI, VCP code 10 = brightness)
// Built-in screen:  org.gnome.SettingsDaemon.Power.Screen "Brightness" over D-Bus

var BG_DEFAULTS = {
    step: 5,               // % per wheel notch
    fineStep: 1,           // % per notch with Shift
    extReadSeconds: 60,    // how often to read the external monitor again
    holdMs: 2000,          // after a change, trust our own value for this long
    hoverCooldownMs: 3000, // hover read at most this often
    ddcutil: 'ddcutil',
    ddcutilExtraArgs: [],  // e.g. ["--bus", "6"] or ["--sleep-multiplier", ".5"]
};

function bgClamp(v) {
    v = Math.round(Number(v) || 0);
    return Math.max(0, Math.min(100, v));
}

var BrightCore = class BrightCore {
    constructor(deps) {
        this._d = deps;
        this._listeners = [];
        this.ext = {ok: false, value: -1, max: 100};
        this.int = {ok: false, value: -1};
        this._hold = {ext: -1, int: -1, until: 0};
        this._extBusy = false;
        this._extPending = null;
        this._extReadPending = false;
        this._intBusy = false;
        this._intPending = null;
        this._lastUser = 0;
        this._lastHoverRead = 0;
        this._destroyed = false;
        this._timer = 0;
        this._proxy = null;
        this._proxySignal = 0;
        this._warned = false;
        this._dir = `${deps.GLib.get_user_config_dir()}/brightgauge`;
        this.config = this._loadConfig();
        this.mode = this._loadMode();
    }

    // ---------------------------------------------------------------- lifecycle
    start() {
        const {GLib} = this._d;
        this._connectInternal();
        this.requestRead();
        this._timer = GLib.timeout_add_seconds(GLib.PRIORITY_DEFAULT, Math.max(5, this.config.extReadSeconds), () => {
            if (Date.now() - this._lastUser > 3000)
                this.requestRead();
            return GLib.SOURCE_CONTINUE;
        });
    }

    destroy() {
        this._destroyed = true;
        this._listeners = [];
        if (this._timer) {
            this._d.GLib.source_remove(this._timer);
            this._timer = 0;
        }
        if (this._proxy && this._proxySignal) {
            this._proxy.disconnect(this._proxySignal);
            this._proxySignal = 0;
        }
        this._proxy = null;
    }

    onChange(cb) {
        this._listeners.push(cb);
    }

    _emit() {
        if (this._destroyed)
            return;
        for (const cb of this._listeners) {
            try {
                cb();
            } catch (e) {
                logError(e, 'BrightGauge');
            }
        }
    }

    // ---------------------------------------------------------------- files (~/.config/brightgauge)
    _readText(name) {
        const {GLib} = this._d;
        try {
            const [ok, bytes] = GLib.file_get_contents(`${this._dir}/${name}`);
            return ok ? new TextDecoder().decode(bytes) : null;
        } catch (e) {
            return null;
        }
    }

    _loadConfig() {
        const cfg = Object.assign({}, BG_DEFAULTS);
        const text = this._readText('config.json');
        if (text) {
            try {
                Object.assign(cfg, JSON.parse(text));
            } catch (e) {
                log(`BrightGauge: config.json is not valid JSON: ${e.message}`);
            }
        }
        return cfg;
    }

    _loadMode() {
        const m = (this._readText('mode.txt') || '').trim();
        return ['ext', 'int', 'both'].includes(m) ? m : 'ext';
    }

    _saveMode() {
        const {GLib} = this._d;
        try {
            GLib.mkdir_with_parents(this._dir, 0o755);
            GLib.file_set_contents(`${this._dir}/mode.txt`, this.mode);
        } catch (e) {
            log(`BrightGauge: could not save mode: ${e.message}`);
        }
    }

    // ---------------------------------------------------------------- what to show / control
    twoScreens() {
        return this.ext.ok && this.int.ok;
    }

    active() {
        if (this.twoScreens()) {
            if (this.mode === 'both')
                return {ext: true, int: true};
            if (this.mode === 'int')
                return {ext: false, int: true};
            return {ext: true, int: false};
        }
        if (this.ext.ok)
            return {ext: true, int: false};
        if (this.int.ok)
            return {ext: false, int: true};
        return {ext: false, int: false};
    }

    _holding() {
        return Date.now() < this._hold.until;
    }

    cur(which) {
        if (this._holding() && this._hold[which] >= 0)
            return this._hold[which];
        return this[which].value;
    }

    // the number shown: external when it is controlled, otherwise internal
    primary() {
        const a = this.active();
        if (a.ext)
            return this.cur('ext');
        if (a.int)
            return this.cur('int');
        return -1;
    }

    // set the shown number; "both" moves the internal screen by the same amount
    setPrimary(v) {
        const a = this.active();
        const ce = this.cur('ext'), ci = this.cur('int');
        let te = -1, ti = -1;
        v = bgClamp(v);
        if (a.ext && a.int) {
            te = v;
            ti = bgClamp(ci + (te - ce));
        } else if (a.ext) {
            te = v;
        } else if (a.int) {
            ti = v;
        } else {
            return;
        }
        if (te === ce && (ti < 0 || ti === ci) && this._holding())
            return;
        this._hold = {ext: te >= 0 ? te : ce, int: ti >= 0 ? ti : ci, until: Date.now() + this.config.holdMs};
        this._lastUser = Date.now();
        if (te >= 0) {
            this._extPending = te;
            this._pumpExt();
        }
        if (ti >= 0) {
            this._intPending = ti;
            this._pumpInt();
        }
        this._emit();
    }

    step(notches, fine) {
        const p = this.primary();
        if (p < 0 || !notches)
            return;
        this.setPrimary(p + notches * (fine ? this.config.fineStep : this.config.step));
    }

    // same mark as the only controlled one -> both / while both -> only the pressed one / other mark -> that one
    pressMark(which) {
        if (!this.twoScreens())
            return;
        if (this.mode === 'both')
            this.mode = which;
        else if (this.mode === which)
            this.mode = 'both';
        else
            this.mode = which;
        this._saveMode();
        this._emit();
    }

    hoverRead() {
        const now = Date.now();
        if (now - this._lastHoverRead < this.config.hoverCooldownMs)
            return;
        this._lastHoverRead = now;
        this.requestRead();
    }

    requestRead() {
        this._extReadPending = true;
        this._pumpExt();
        this._readInternal();
    }

    // ---------------------------------------------------------------- external monitor (ddcutil)
    // Commands are sent one at a time. While one runs, only the newest wanted value is kept,
    // so fast scrolling never piles up ddcutil processes.
    _run(args) {
        const {Gio} = this._d;
        return new Promise(resolve => {
            let proc;
            try {
                proc = Gio.Subprocess.new(
                    [this.config.ddcutil, ...this.config.ddcutilExtraArgs, ...args],
                    Gio.SubprocessFlags.STDOUT_PIPE | Gio.SubprocessFlags.STDERR_PIPE);
            } catch (e) {
                if (!this._warned) {
                    this._warned = true;
                    log(`BrightGauge: cannot run ddcutil: ${e.message}`);
                }
                resolve({ok: false, out: ''});
                return;
            }
            proc.communicate_utf8_async(null, null, (p, res) => {
                try {
                    const [, out] = p.communicate_utf8_finish(res);
                    resolve({ok: p.get_successful(), out: out || ''});
                } catch (e) {
                    resolve({ok: false, out: ''});
                }
            });
        });
    }

    _pumpExt() {
        if (this._extBusy || this._destroyed)
            return;

        if (this._extPending !== null) {
            const v = this._extPending;
            this._extPending = null;
            this._extBusy = true;
            const raw = Math.round(v * (this.ext.max || 100) / 100);
            this._run(['setvcp', '10', String(raw), '--noverify']).then(r => {
                if (r.ok)
                    this.ext.value = v;
                else
                    this.ext.ok = false;
            }).finally(() => {
                this._extBusy = false;
                this._emit();
                this._pumpExt();
            });
            return;
        }

        if (this._extReadPending) {
            this._extReadPending = false;
            if (this._holding())
                return;   // the user is adjusting right now; do not fight with them
            this._extBusy = true;
            this._run(['getvcp', '10', '--brief']).then(r => {
                const m = r.ok ? /VCP\s+10\s+C\s+(\d+)\s+(\d+)/.exec(r.out) : null;
                if (m) {
                    const max = Number(m[2]) || 100;
                    this.ext = {ok: true, value: bgClamp(Number(m[1]) * 100 / max), max};
                } else {
                    this.ext = {ok: false, value: -1, max: this.ext.max};
                }
            }).finally(() => {
                this._extBusy = false;
                this._emit();
                this._pumpExt();
            });
        }
    }

    // ---------------------------------------------------------------- built-in screen (GNOME D-Bus)
    _connectInternal() {
        const {Gio} = this._d;
        Gio.DBusProxy.new_for_bus(
            Gio.BusType.SESSION, Gio.DBusProxyFlags.NONE, null,
            'org.gnome.SettingsDaemon.Power',
            '/org/gnome/SettingsDaemon/Power',
            'org.gnome.SettingsDaemon.Power.Screen',
            null,
            (src, res) => {
                if (this._destroyed)
                    return;
                try {
                    this._proxy = Gio.DBusProxy.new_for_bus_finish(res);
                } catch (e) {
                    this._proxy = null;
                    return;
                }
                // fires the moment brightness changes (Fn keys, GNOME's own slider…)
                this._proxySignal = this._proxy.connect('g-properties-changed', () => this._readInternal());
                this._readInternal();
            });
    }

    _readInternal() {
        if (!this._proxy)
            return;
        const variant = this._proxy.get_cached_property('Brightness');
        const n = variant ? variant.unpack() : -1;
        if (typeof n === 'number' && n >= 0) {
            this.int.ok = true;
            if (!this._intBusy)
                this.int.value = n;
        } else {
            this.int = {ok: false, value: -1};
        }
        this._emit();
    }

    _pumpInt() {
        if (this._intBusy || !this._proxy || this._intPending === null || this._destroyed)
            return;
        const {GLib, Gio} = this._d;
        const v = this._intPending;
        this._intPending = null;
        this._intBusy = true;
        this._proxy.call(
            'org.freedesktop.DBus.Properties.Set',
            new GLib.Variant('(ssv)', ['org.gnome.SettingsDaemon.Power.Screen', 'Brightness', new GLib.Variant('i', v)]),
            Gio.DBusCallFlags.NONE, -1, null,
            (p, res) => {
                try {
                    p.call_finish(res);
                    this.int.value = v;
                } catch (e) {
                    log(`BrightGauge: could not set built-in brightness: ${e.message}`);
                }
                this._intBusy = false;
                this._emit();
                this._pumpInt();
            });
    }
};

// ------------------------------------------------------------------ top bar indicator
// Top bar: mark(s) of the controlled screen + "50%". Wheel = 5% (Shift = 1%). Click = menu.
// Menu: "BRIGHTNESS" + marks (switch the screen) + GNOME's own slider.
var buildIndicator = function (deps, core) {
    const {St, Clutter, Gio, PanelMenu, PopupMenu, Slider} = deps;
    const EXT_ICON = ['video-display-symbolic'];
    const INT_ICON = ['computer-laptop-symbolic', 'computer-symbolic'];
    const themed = names => new Gio.ThemedIcon({names});

    const button = new PanelMenu.Button(0.0, 'BrightGauge', false);
    const box = new St.BoxLayout({style_class: 'panel-status-menu-box brightgauge-panel'});
    const pExt = new St.Icon({gicon: themed(EXT_ICON), style_class: 'system-status-icon'});
    const pInt = new St.Icon({gicon: themed(INT_ICON), style_class: 'system-status-icon'});
    const pLabel = new St.Label({text: '--%', y_align: Clutter.ActorAlign.CENTER, style_class: 'brightgauge-panel-label'});
    box.add_child(pExt);
    box.add_child(pInt);
    box.add_child(pLabel);
    button.add_child(box);

    // menu: header row
    const header = new PopupMenu.PopupBaseMenuItem({reactive: false, can_focus: false});
    const caps = new St.Label({text: 'BRIGHTNESS', style_class: 'brightgauge-caps', x_expand: true, y_align: Clutter.ActorAlign.CENTER});
    const makeMark = (names, which) => {
        const b = new St.Button({
            style_class: 'brightgauge-mark',
            child: new St.Icon({gicon: themed(names), icon_size: 22}),
            can_focus: true,
        });
        b.connect('clicked', () => core.pressMark(which));
        return b;
    };
    const mExt = makeMark(EXT_ICON, 'ext');
    const mInt = makeMark(INT_ICON, 'int');
    header.add_child(caps);
    header.add_child(mExt);
    header.add_child(mInt);
    button.menu.addMenuItem(header);

    // menu: slider row
    const sliderItem = new PopupMenu.PopupBaseMenuItem({activate: false});
    const slider = new Slider.Slider(0);
    slider.x_expand = true;
    sliderItem.add_child(slider);
    button.menu.addMenuItem(sliderItem);
    let syncing = false;
    slider.connect('notify::value', () => {
        if (!syncing)
            core.setPrimary(slider.value * 100);
    });

    // wheel on the top bar item
    let acc = 0;
    button.connect('scroll-event', (actor, event) => {
        if (event.is_pointer_emulated && event.is_pointer_emulated())
            return Clutter.EVENT_STOP;
        const fine = (event.get_state() & Clutter.ModifierType.SHIFT_MASK) !== 0;
        let notches = 0;
        switch (event.get_scroll_direction()) {
        case Clutter.ScrollDirection.UP:
        case Clutter.ScrollDirection.LEFT:   // Shift + wheel can arrive as a sideways scroll
            notches = 1;
            break;
        case Clutter.ScrollDirection.DOWN:
        case Clutter.ScrollDirection.RIGHT:
            notches = -1;
            break;
        case Clutter.ScrollDirection.SMOOTH: {
            const [dx, dy] = event.get_scroll_delta();
            acc -= dy !== 0 ? dy : dx;
            while (acc >= 1) {
                notches++;
                acc -= 1;
            }
            while (acc <= -1) {
                notches--;
                acc += 1;
            }
            break;
        }
        }
        core.step(notches, fine);
        return Clutter.EVENT_STOP;
    });

    // read the external monitor again when the pointer comes near or the menu opens
    button.connect('enter-event', () => {
        core.hoverRead();
        return Clutter.EVENT_PROPAGATE;
    });
    button.menu.connect('open-state-changed', (menu, open) => {
        if (open)
            core.hoverRead();
    });

    const setMark = (b, state) => {
        for (const c of ['brightgauge-mark-on', 'brightgauge-mark-off', 'brightgauge-mark-single'])
            b.remove_style_class_name(c);
        b.add_style_class_name(`brightgauge-mark-${state}`);
    };

    const refresh = () => {
        const two = core.twoScreens();
        const a = core.active();
        const p = core.primary();

        pLabel.text = p >= 0 ? `${p}%` : '--%';
        pExt.visible = a.ext || (!a.ext && !a.int);
        pInt.visible = a.int;

        if (two) {
            mExt.visible = true;
            mInt.visible = true;
            setMark(mExt, a.ext ? 'on' : 'off');
            setMark(mInt, a.int ? 'on' : 'off');
        } else if (core.int.ok && !core.ext.ok) {
            mExt.visible = false;
            mInt.visible = true;
            setMark(mInt, 'single');
        } else {
            mInt.visible = false;
            mExt.visible = true;
            setMark(mExt, 'single');
        }

        if (p >= 0) {
            syncing = true;
            slider.value = p / 100;
            syncing = false;
        }
        slider.reactive = p >= 0;
    };

    core.onChange(refresh);
    refresh();

    return {
        button,
        destroy() {
            button.destroy();
        },
    };
};
