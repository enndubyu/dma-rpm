import glob
import re
import subprocess

for el in (8, 9, 10):
    for prefix in ('dma', 'dma-git'):
        matches = glob.glob('/packaging/results/el%d-x86_64/%s/RPMS/x86_64/%s-0*.rpm' % (el, prefix, prefix))
        assert len(matches) == 1, matches
        package = matches[0]
        def query(*args):
            return subprocess.check_output(['rpm', '-qp'] + list(args) + [package], universal_newlines=True)
        metadata = query('--qf', '%{NAME} %{VERSION}-%{RELEASE} %{LICENSE}\n')
        assert 'AND ISC' in metadata
        assert '.el%d' % el in metadata
        paths = query('-l')
        assert re.search(r'^/usr/share/licenses/[^/]+/dfcompat\.c$', paths, re.M)
        requirements = query('--requires')
        limit = {8: (2, 28), 9: (2, 34), 10: (2, 39)}[el]
        versions = [tuple(map(int, pair)) for pair in re.findall(r'GLIBC_(\d+)\.(\d+)', requirements)]
        assert all(version <= limit for version in versions), (metadata, versions)
        if prefix == 'dma-git':
            assert query('--conflicts').strip() == 'dma'
            assert not re.search(r'^dma(?:\s|\(|$)', query('--provides'), re.M)
            assert not query('--obsoletes').strip()
        print(metadata.strip())
        print('license notice present; target glibc requirements verified')
print('PACKAGE_CONTENTS_OK')
