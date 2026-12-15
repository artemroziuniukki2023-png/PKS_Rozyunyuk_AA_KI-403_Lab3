#!/usr/bin/env python3
"""Діаграми станів FSM master і slave (Graphviz) -> docs/fsm_master.png, docs/fsm_slave.png"""
import os, subprocess
HERE = os.path.dirname(os.path.abspath(__file__))

def dot(name, title, edges, rank=None):
    L = ['digraph G {', 'rankdir=TB; nodesep=0.7; ranksep=0.7; size="10,11"; splines=true; pad=0.3;',
         f'label="{title}"; labelloc=t; fontsize=18; fontname="Arial-BoldMT";',
         'node [shape=ellipse, style=filled, fillcolor="#e8f1fb", color="#1f4e79", penwidth=2, fontname="Arial-BoldMT", fontsize=14, margin="0.18,0.08"];',
         'edge [fontname="Arial", fontsize=11, color="#333333", arrowsize=0.9];',
         'reset [shape=point, width=0.12, fillcolor="#1f4e79", color="#1f4e79"]; reset -> IDLE;']
    for a, b, lab in edges:
        L.append(f'{a} -> {b} [label="{lab}"];')
    L.append('}')
    src = os.path.join(HERE, 'docs', name + '.dot')
    open(src, 'w', encoding='utf8').write('\n'.join(L))
    subprocess.run(['dot', '-Tpng', '-Gdpi=150', src, '-o', os.path.join(HERE, 'docs', name + '.png')], check=True)
    os.remove(src)

os.makedirs(os.path.join(HERE, 'docs'), exist_ok=True)
dot('fsm_master', 'Діаграма станів i2c_master', [
    ('IDLE', 'START1', 'start = 1'), ('START1', 'START2', 'SDA ← 0 (START)'), ('START2', 'TX_BIT', 'SCL ← 0, sr ← addr&rw'),
    ('TX_BIT', 'TX_BIT', '4 чверті на біт, bitc > 0'), ('TX_BIT', 'RX_ACK', 'bitc = 0'),
    ('RX_ACK', 'TX_BIT', 'ACK, rw = 0: байт даних'), ('RX_ACK', 'RX_BIT', 'ACK, rw = 1'),
    ('RX_ACK', 'STOP1', 'NACK або байт даних підтверджено'),
    ('RX_BIT', 'RX_BIT', 'біт від slave, bitc > 0'), ('RX_BIT', 'TX_ACK', 'bitc = 0'), ('TX_ACK', 'STOP1', 'NACK, rvalid = 1'),
    ('STOP1', 'STOP2', 'SCL ← 1'), ('STOP2', 'STOP3', 'SDA ← 1 (STOP)'), ('STOP3', 'IDLE', 'done = 1, ack_err')])
dot('fsm_slave', 'Діаграма станів i2c_slave (START → ADDR_RX, STOP → IDLE з будь-якого стану)', [
    ('IDLE', 'ADDR_RX', 'START'), ('ADDR_RX', 'ADDR_RX', 'біти за фронтом SCL'), ('ADDR_RX', 'ADDR_ACK1', '8 біт'),
    ('ADDR_ACK1', 'ADDR_ACK2', 'спад SCL: ACK, якщо адреса = 0x42'),
    ('ADDR_ACK2', 'WR_RX', 'збіг, R/W = 0'), ('ADDR_ACK2', 'RD_TX', 'збіг, R/W = 1'), ('ADDR_ACK2', 'IDLE', 'адреса не збіглась'),
    ('WR_RX', 'WR_RX', 'біти за фронтом SCL'), ('WR_RX', 'WR_ACK1', '8-й біт, wr_strobe'), ('WR_ACK1', 'WR_ACK2', 'спад SCL: ACK'),
    ('WR_ACK2', 'WR_RX', 'спад SCL'),
    ('RD_TX', 'RD_TX', 'біти за спадом SCL'), ('RD_TX', 'RD_ACK', '8 біт'), ('RD_ACK', 'RD_ACK2', 'фронт SCL: ACK/NACK master'),
    ('RD_ACK2', 'RD_TX', 'ACK: ще байт'), ('RD_ACK2', 'IDLE', 'NACK')])
