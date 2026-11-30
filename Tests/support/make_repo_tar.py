# Builds /tmp/agnet/repo.tar.gz shaped like a GitHub archive, plus hostile entries.
import tarfile, io, os, sys
os.makedirs('/tmp/agnet', exist_ok=True)
sha = 'abc123def4567890abc123def4567890abc123de'
top = 'owner-repo-abc123d'
def add(tf, name, data=b'', mode=0o644, typ=tarfile.REGTYPE, link=''):
    ti = tarfile.TarInfo(name); ti.size = len(data) if typ == tarfile.REGTYPE else 0
    ti.mode = mode; ti.type = typ; ti.linkname = link
    tf.addfile(ti, io.BytesIO(data) if typ == tarfile.REGTYPE else None)
with tarfile.open('/tmp/agnet/repo.tar.gz', 'w:gz', format=tarfile.PAX_FORMAT, pax_headers={'comment': sha}) as tf:
    add(tf, top + '/', typ=tarfile.DIRTYPE, mode=0o755)
    add(tf, top + '/README.md', b'# hello\n')
    add(tf, top + '/src/', typ=tarfile.DIRTYPE, mode=0o755)
    add(tf, top + '/src/main.c', b'int main(){return 0;}\n')
    add(tf, top + '/build.sh', b'#!/bin/sh\n', mode=0o755)
    long = '/'.join(['d' * 60, 'e' * 60, 'f' * 60])
    add(tf, top + '/' + long + '/deep.txt', b'deep')
    add(tf, top + '/link', typ=tarfile.SYMTYPE, link='/etc')
    add(tf, top + '/.git/config', b'[core]\n')
    add(tf, top + '/../escape.txt', b'evil')
    add(tf, '/abs.txt', b'evil')
