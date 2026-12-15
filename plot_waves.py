#!/usr/bin/env python3
"""Осцилограми I2C із VCD-файлу симуляції GHDL (sim/i2c_tb.vcd) -> docs/*.png"""
import os, re, sys
import matplotlib; matplotlib.use('Agg')
import matplotlib.pyplot as plt
HERE = os.path.dirname(os.path.abspath(__file__))
plt.rcParams['font.family'] = 'DejaVu Sans'

def parse(path):
    ids, vals, scope = {}, {}, []
    t = 0; inhdr = True
    with open(path) as f:
        for ln in f:
            ln = ln.strip()
            if inhdr:
                if ln.startswith('$scope'): scope.append(ln.split()[2])
                elif ln.startswith('$upscope'): scope.pop()
                elif ln.startswith('$var') and scope == ['i2c_tb']:
                    p = ln.split(); nm = re.sub(r'\[.*', '', p[4])
                    ids.setdefault(p[3], nm); vals.setdefault(nm, [])
                elif ln.startswith('$enddefinitions'): inhdr = False
                continue
            if ln.startswith('#'): t = int(ln[1:]); continue
            if ln.startswith('b'):
                v, i = ln[1:].split()
                if i in ids: vals[ids[i]].append((t, v))
            elif ln and ln[0] in '01XUZWHLx-' and len(ln) > 1:
                if ln[1:] in ids: vals[ids[ln[1:]]].append((t, ln[0]))
    return vals

V = parse(os.path.join(HERE, 'sim', 'i2c_tb.vcd'))
US = 1e9   # fs -> us

def series(name, t0, t1):
    pts = V[name]; xs, ys = [], []; cur = None
    for t, v in pts:
        if t < t0: cur = v; continue
        if t > t1: break
        if not xs and cur is not None: xs.append(t0); ys.append(cur)
        xs.append(t); ys.append(v)
    if not xs and cur is not None: xs, ys = [t0], [cur]
    if xs: xs.append(t1); ys.append(ys[-1])
    return xs, ys

def val_at(name, t):
    cur = None
    for tt, v in V[name]:
        if tt > t: break
        cur = v
    return cur

def digital(ax, name, t0, t1, label, color):
    xs, ys = series(name, t0, t1)
    ys = [1 if y in ('1', 'H') else 0 for y in ys]
    ax.step([x / US for x in xs], ys, where='post', color=color, lw=1.8)
    ax.set_ylim(-0.3, 1.4); ax.set_yticks([0, 1]); ax.set_ylabel(label, rotation=0, ha='right', va='center', fontsize=10)
    ax.grid(True, alpha=0.3)

def bus(ax, name, t0, t1, label, color):
    xs, ys = series(name, t0, t1)
    ax.set_ylim(0, 1); ax.set_yticks([]); ax.set_ylabel(label, rotation=0, ha='right', va='center', fontsize=10)
    for i in range(len(xs) - 1):
        a, b = xs[i] / US, xs[i + 1] / US
        v = ys[i]
        try: txt = '0x%02X' % int(v, 2)
        except Exception: txt = str(v)
        ax.fill_between([a, b], 0.1, 0.9, color=color, alpha=0.35, lw=0)
        ax.plot([a, b], [0.1, 0.1], color=color); ax.plot([a, b], [0.9, 0.9], color=color)
        if b - a > 6 and 'U' not in str(v) and 'X' not in str(v): ax.text((a + b) / 2, 0.5, txt, ha='center', va='center', fontsize=10)
    ax.grid(True, alpha=0.3)

def bits_on_scl(t0, t1, sclname='scl', sdaname='bus_sda'):
    """повертає список (час, значення SDA) у моменти зростання SCL"""
    res = []; prev = None
    for t, v in V[sclname]:
        if t0 <= t <= t1 and v == '1' and prev == '0':
            res.append((t, 1 if val_at(sdaname, t) in ('1', 'H') else 0))
        prev = v
    return res

def transactions():
    """моменти START/STOP: список (t_start, t_stop)"""
    ev = []; cur_scl = None; cur_sda = None
    merged = sorted([(t, 'scl', v) for t, v in V['scl']] + [(t, 'sda', v) for t, v in V['bus_sda']])
    st = None; out = []
    for t, k, v in merged:
        if k == 'scl': prev_scl, cur_scl = cur_scl, v
        else:
            prev_sda, cur_sda = cur_sda, v
            if cur_scl == '1' and prev_sda == '1' and v == '0': st = t
            if cur_scl == '1' and prev_sda == '0' and v == '1' and st is not None: out.append((st, t)); st = None
    return out

def draw_frame(ax, t0, t1, sig_scl='scl', sig_sda='bus_sda', rw_read=False, nack=False, ext=False):
    bits = bits_on_scl(t0, t1, sig_scl, sig_sda)
    labels = []
    for i, (t, b) in enumerate(bits):
        if i < 7: labels.append(f'A{6 - i}\n{b}')
        elif i == 7: labels.append('R/W\n' + str(b))
        elif i == 8: labels.append('ACK' if b == 0 else 'NACK')
        elif i < 17: labels.append(f'D{16 - i}\n{b}')
        elif i == 17: labels.append('ACK' if b == 0 else 'NACK')
        else: labels.append('')
    for (t, b), lab in zip(bits, labels):
        ax.text(t / US, 1.55, lab, ha='center', va='bottom', fontsize=8, color='#222')
        ax.axvline(t / US, color='#bbbbbb', lw=0.6, ls=':')

def plot_frame(fname, title, t0, t1, rows):
    fig, axs = plt.subplots(len(rows), 1, figsize=(15, 1.15 * len(rows) + 1.4), sharex=True)
    for ax, (kind, nm, lab, col) in zip(axs, rows):
        (digital if kind == 'd' else bus)(ax, nm, t0, t1, lab, col)
    axs[-1].set_xlabel('час, мкс')
    axs[0].set_title(title, fontsize=12, pad=26)
    xl = (t0 / US, t1 / US); axs[0].set_xlim(*xl)
    fig.tight_layout(h_pad=0.2)
    return fig, axs

def save(fig, name): fig.savefig(os.path.join(HERE, 'docs', name), dpi=140, bbox_inches='tight'); plt.close(fig)

if __name__ == '__main__':
    os.makedirs(os.path.join(HERE, 'docs'), exist_ok=True)
    tr = transactions(); print('транзакцій:', len(tr))
    base = [('d', 'scl', 'SCL', '#1f77b4'), ('d', 'bus_sda', 'SDA (шина)', '#d62728'), ('d', 'm_sda', 'SDA master', '#ff7f0e'),
            ('d', 's_sda', 'SDA slave', '#2ca02c'), ('d', 'busy', 'busy', '#555555'), ('d', 'ack_err', 'ack_err', '#9467bd')]
    names = [('wave1_write_A5.png', 'Запис байта 0xA5 за адресою 0x42 (S, A6…A0, W, ACK, D7…D0, ACK, P)', 0),
             ('wave2_read_A5.png', 'Читання байта 0xA5 з адреси 0x42 (master завершує читання NACK)', 1),
             ('wave3_nack.png', 'Невірна адреса 0x13: ніхто не підтверджує (NACK), master завершує транзакцію', 8)]
    for fn, ti, k in names:
        t0, t1 = tr[k]; m = (t1 - t0) * 0.04
        fig, axs = plot_frame(fn, ti, t0 - m, t1 + m, base)
        draw_frame(axs[0], t0 - m, t1 + m)
        save(fig, fn)
    # зовнішній master
    ext = tr[-2]; t0, t1 = ext; m = (t1 - t0) * 0.04
    rows = [('d', 'bb_scl', 'SCL (зовн.)', '#1f77b4'), ('d', 'bus_sda', 'SDA (шина)', '#d62728'), ('d', 'bb_sda', 'SDA зовн. master', '#ff7f0e'),
            ('d', 's_sda', 'SDA slave', '#2ca02c'), ('b', 'reg_q', 'reg_q slave', '#9467bd')]
    fig, axs = plot_frame('wave4_external.png', 'Тест 4: зовнішній (побітовий) master пише 0x5A у slave', t0 - m, t1 + m, rows)
    for (t, b), lab in zip(bits_on_scl(t0 - m, t1 + m, 'scl', 'bus_sda'), ['A6','A5','A4','A3','A2','A1','A0','R/W','ACK'] + ['D%d' % i for i in range(7, -1, -1)] + ['ACK']):
        axs[0].text(t / US, 1.55, lab, ha='center', va='bottom', fontsize=8)
        axs[0].axvline(t / US, color='#bbbbbb', lw=0.6, ls=':')
    save(fig, 'wave4_external.png')
    # загальна картина
    t1 = V['sim_done'][-1][0] if V.get('sim_done') else max(t for t, _ in V['scl'])
    t1 = max(t for t, _ in V['scl'])
    rows = [('d', 'scl', 'SCL', '#1f77b4'), ('d', 'bus_sda', 'SDA', '#d62728'), ('b', 'wdata', 'wdata', '#ff7f0e'),
            ('b', 'rdata', 'rdata', '#2ca02c'), ('b', 'reg_q', 'reg_q slave', '#9467bd'), ('d', 'ack_err', 'ack_err', '#555555')]
    fig, axs = plot_frame('wave5_overview.png', 'Загальна картина симуляції: 9 транзакцій master + зовнішній master', 0, t1, rows)
    save(fig, 'wave5_overview.png')
    # такт і скидання
    rows = [('d', 'clk', 'clk (50 МГц)', '#1f77b4'), ('d', 'rst', 'rst', '#d62728'), ('d', 'start', 'start', '#2ca02c'), ('d', 'scl', 'SCL', '#ff7f0e')]
    fig, axs = plot_frame('wave0_clk_reset.png', 'Початок симуляції: такт 50 МГц (період 20 нс), скидання та перший запуск', 0, 2_000_000_00 * 1, rows)
    axs[0].set_xlim(0, 0.6); save(fig, 'wave0_clk_reset.png')
