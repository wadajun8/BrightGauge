// extension.js — BrightGauge for GNOME 42–44 (old imports.* format, Ubuntu 22.04)
// install.sh copies this file as extension.js on GNOME 42–44. The logic lives in core.js.

const {GLib, Gio, St, Clutter} = imports.gi;
const Main = imports.ui.main;
const PanelMenu = imports.ui.panelMenu;
const PopupMenu = imports.ui.popupMenu;
const Slider = imports.ui.slider;
const ExtensionUtils = imports.misc.extensionUtils;

const Me = ExtensionUtils.getCurrentExtension();
const Core = Me.imports.core;

class BrightGaugeExtension {
    enable() {
        const deps = {GLib, Gio, St, Clutter, PanelMenu, PopupMenu, Slider};
        this._core = new Core.BrightCore(deps);
        this._indicator = Core.buildIndicator(deps, this._core);
        Main.panel.addToStatusArea(Me.metadata.uuid, this._indicator.button, 0, 'right');
        this._core.start();
    }

    disable() {
        if (this._core)
            this._core.destroy();
        this._core = null;
        if (this._indicator)
            this._indicator.destroy();
        this._indicator = null;
    }
}

function init() {
    return new BrightGaugeExtension();
}
