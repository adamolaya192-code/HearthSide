#!/usr/bin/env python3
import os, sys, subprocess, tempfile, shutil, plistlib
from pathlib import Path

os.chdir(Path(__file__).resolve().parent)
mode = sys.argv[1] if len(sys.argv)>1 else 'build'
if mode not in ('check','install','build'):
    sys.exit('Usage: python3 build.py [build|check|install]')
def run(*args): subprocess.run(args, check=True)
meta = dict(CFBundleIdentifier='local.HearthSide',CFBundleDisplayName='炉边记牌',CFBundleName='炉边记牌',
    CFBundleExecutable='HearthSide',CFBundleIconFile='HearthSide.icns',CFBundlePackageType='APPL',
    CFBundleShortVersionString='1.10.0',CFBundleVersion='11000',CFBundleDevelopmentRegion='zh_CN',
    NSHighResolutionCapable=True,LSMinimumSystemVersion='14.0',LSMultipleInstancesProhibited=True,
    NSPrincipalClass='NSApplication')
with tempfile.TemporaryDirectory(prefix='hearthside-') as tmp:
    tmp = Path(tmp)
    bundle = tmp/'炉边记牌.app'
    contents = bundle/'Contents'
    exe = contents/'MacOS/HearthSide'
    res = contents/'Resources'
    res.mkdir(parents=True)
    exe.parent.mkdir()
    icons = tmp/'HearthSide.iconset'
    icons.mkdir()
    run('swift','Tools/Icon.swift',icons)
    run('iconutil','-c','icns',icons,'-o',res/'HearthSide.icns')
    shutil.copy('Resources/cards.tsv',res)
    shutil.copy('Resources/details.json',res)
    shutil.copy('Resources/source.json',res)
    shutil.copy('Resources/Empire.png',res)
    if mode=='check': meta['CFBundleIdentifier'] += '.Check'
    (contents/'Info.plist').write_bytes(plistlib.dumps(meta))
    extra = ['-D','UI_CHECK','Tests/WindowCheck.swift'] if mode=='check' else []
    run('swiftc','-swift-version','5','-O','-whole-module-optimization','-target','arm64-apple-macos14.0',
        *sorted(Path('Sources').glob('*.swift')),*extra,'-o',exe)
    run('codesign','--force','-s','-',bundle)
    run('codesign','--verify','--strict',bundle)
    if mode=='check':
        surface = tmp/'DisplayCheck.app/Contents'
        (surface/'MacOS').mkdir(parents=True)
        spec = dict(CFBundleIdentifier="local.HearthSide.DisplayCheck",CFBundleExecutable="DisplayCheck",
                    CFBundlePackageType="APPL",CFBundleName="浮窗测试")
        (surface/'Info.plist').write_bytes(plistlib.dumps(spec))
        run('swiftc','Tests/Surface.swift','-o',surface/'MacOS/DisplayCheck')
        run('codesign','-s','-','--force',surface.parent)
        os.environ['TEST_SUPPORT'] = str(tmp/'support')
        run(exe,surface/'MacOS/DisplayCheck')
    else:
        parent = Path.home()/'Applications' if mode=='install' else Path.cwd()/'build'
        parent.mkdir(exist_ok=True)
        dest = parent/bundle.name
        if dest.exists():
            old=plistlib.loads((dest/'Contents/Info.plist').read_bytes())
            if dest.is_symlink() or old['CFBundleIdentifier']!=meta['CFBundleIdentifier']:
                sys.exit('同名应用已存在，未替换。')
            dest.rename(tmp/'previous.app')
        try:
            bundle.rename(dest)
        except OSError:
            if (tmp/'previous.app').exists(): (tmp/'previous.app').rename(dest)
            raise
        print(dest)
