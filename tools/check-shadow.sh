#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 - "$@" <<'PYTHON'
"""Run the production pure-Rust shadow helpers and their tests on the host.

No Windows libraries or game files are used. Optional --bench compares the
current diff searches with the committed HEAD version on synthetic 64 KiB
pieces. This is a CPU microbenchmark, not a gameplay/FPS benchmark.
"""
import argparse
from pathlib import Path
import subprocess

ROOT = Path.cwd()
SOURCE = 'crates/victory-gpu/src/shadow.rs'


def between(text, start, end):
    begin = text.index(start)
    return text[begin:text.index(end, begin)]


parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--bench', action='store_true')
args = parser.parse_args()
source = (ROOT / SOURCE).read_text()
searches = between(source, 'const DIFF_BLOCK:', 'thread_local! {')
pool = between(source, 'fn trim_pool(', '/// Maximum idle snapshot capacity')
tests = between(source, '#[cfg(test)]\nmod pool_tests', '/// Whether the PC is short')
tests += between(source, '#[cfg(test)]\nmod difference_tests', '/// The unit shader writes')
out = ROOT / 'target' / 'shadow-native'
out.mkdir(parents=True, exist_ok=True)
unit = out / 'tests.rs'
workers = between(source, 'type Job =', '/// With [`wide_back`]: the snapshots noted')
workers += between(source, 'fn copy_jobs(', '/// With [`wide_back`]: for each of `work`')
workers += between(source, 'fn find_pieces(', '/// Since the last frame-rate line, of the shader-written')
tests += between(source, '#[cfg(test)]\nmod wide_tests', '/// Since the last frame-rate line, of [`Shadow::merge_under_writes`]')
relay = between(source, '#[derive(Default)]\nstruct Flights', '/// Snapshot memory kept for reuse')
relay += between(source, 'fn changed_runs(', '/// Host copies alive')
unit.write_text('#![allow(dead_code)]\nuse std::sync::{Arc, Mutex};\nconst PIECE: usize = 64 << 10;\n' + searches + pool + workers + relay + tests)
subprocess.run(['rustc', '--edition=2024', '--test', str(unit), '-o', str(out / 'tests')], cwd=ROOT, check=True)
subprocess.run([str(out / 'tests')], cwd=ROOT, check=True)

if args.bench:
    baseline = subprocess.check_output(['git', 'show', f'HEAD:{SOURCE}'], cwd=ROOT, text=True)
    old = between(baseline, 'fn first_difference(', '#[cfg(test)]')
    # Nested modules give both implementations identical calling conventions.
    def exported(code):
        return code.replace('fn first_difference(', 'pub fn first_difference(').replace('fn last_difference(', 'pub fn last_difference(')
    bench = 'mod old {\n' + exported(old) + '\n}\nmod new {\n' + exported(searches) + '\n}\n'
    bench += r'''
use std::{hint::black_box, time::Instant};
fn measure(f: fn(&[u8], &[u8]) -> Option<usize>, a: &[u8], b: &[u8]) -> u128 {
    let start = Instant::now();
    for _ in 0..20000 { black_box(f(black_box(a), black_box(b))); }
    start.elapsed().as_nanos()
}
fn main() {
    let a = vec![0x5a; 65536];
    for (name, changes) in [("equal", vec![]), ("middle", vec![32768]),
                            ("ends", vec![0, 65535]), ("tail", vec![65535])] {
        let mut b = a.clone();
        for at in changes { b[at] ^= 0x80; }
        let mut old = Vec::new();
        let mut new = Vec::new();
        for round in 0..7 {
            let baseline = || measure(old::first_difference, &a, &b) + measure(old::last_difference, &a, &b);
            let current = || measure(new::first_difference, &a, &b) + measure(new::last_difference, &a, &b);
            let (x, y) = if round % 2 == 0 { (baseline(), current()) } else {
                let y = current(); (baseline(), y)
            };
            old.push(x); new.push(y);
        }
        old.sort_unstable(); new.sort_unstable();
        println!("{name}: old {:.1} ns/pair, current {:.1} ns/pair, {:.2}x", old[3] as f64 / 20000., new[3] as f64 / 20000., old[3] as f64 / new[3] as f64);
    }
}
'''
    unit = out / 'bench.rs'
    unit.write_text(bench)
    subprocess.run(['rustc', '--edition=2024', '-O', str(unit), '-o', str(out / 'bench')], cwd=ROOT, check=True)
    subprocess.run([str(out / 'bench')], cwd=ROOT, check=True)

PYTHON
