// extension.js — BrightGauge for GNOME 45 and later (ES module format)
// install.sh copies this file as extension.js on GNOME 45+. The logic lives in core.js.

import GLib from 'gi://GLib';
import Gio from 'gi://Gio';
import St from 'gi://St';
import Clutter from 'gi://Clutter';

import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import * as PanelMenu from 'resource:///org/gnome/shell/ui/panelMenu.js';
import * as PopupMenu from 'resource:///org/gnome/shell/ui/popupMenu.js';
import * as Slider from 'resource:///org/gnome/shell/ui/slider.js';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';

import {BrightCore, buildIndicator} from './core.js';

export default class BrightGaugeExtension extends Extension {
    enable() {
        const deps = {GLib, Gio, St, Clutter, PanelMenu, PopupMenu, Slider};
        this._core = new BrightCore(deps);
        this._indicator = buildIndicator(deps, this._core);
        Main.panel.addToStatusArea(this.uuid, this._indicator.button, 0, 'right');
        this._core.start();
    }

    disable() {
        this._core?.destroy();
        this._core = null;
        this._indicator?.destroy();
        this._indicator = null;
    }
}
