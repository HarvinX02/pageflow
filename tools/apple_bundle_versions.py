"""Check the real iOS deployment targets in thin or universal Mach-O binaries."""
from pathlib import Path
import plistlib
import re
import struct


def version(value):
    if not isinstance(value, str) or not re.fullmatch(r'\d+(?:\.\d+){0,2}', value):
        raise ValueError('Missing or invalid MinimumOSVersion')
    parts = tuple(int(part) for part in value.split('.'))
    return parts + (0,) * (3 - len(parts))


def version_text(value):
    return '.'.join(str(part) for part in value[:2 if value[2] == 0 else 3])


def _binary_targets(data, universal=True):
    magic = bytes(data[:4])
    fat = {b'\xca\xfe\xba\xbe': ('>', False), b'\xbe\xba\xfe\xca': ('<', False),
           b'\xca\xfe\xba\xbf': ('>', True), b'\xbf\xba\xfe\xca': ('<', True)}
    if magic in fat and universal:
        endian, wide = fat[magic]
        count, = struct.unpack_from(endian + 'I', data, 4)
        entry_size = 32 if wide else 20
        if not 0 < count <= 32 or 8 + count * entry_size > len(data):
            raise ValueError('Invalid universal Mach-O header')
        targets = []
        for index in range(count):
            offset, size = struct.unpack_from(endian + ('QQ' if wide else 'II'),
                                              data, 8 + index * entry_size + 8)
            if offset < 8 + count * entry_size or size < 28 or offset + size > len(data):
                raise ValueError('Invalid universal Mach-O slice')
            targets.extend(_binary_targets(data[offset:offset + size], universal=False))
        return targets
    thin = {b'\xcf\xfa\xed\xfe': ('<', 32), b'\xfe\xed\xfa\xcf': ('>', 32),
            b'\xce\xfa\xed\xfe': ('<', 28), b'\xfe\xed\xfa\xce': ('>', 28)}
    if magic not in thin:
        raise ValueError('Expected a Mach-O executable, not a static archive')
    endian, header_size = thin[magic]
    count, command_size = struct.unpack_from(endian + 'II', data, 16)
    end = header_size + command_size
    if count > 10000 or end > len(data):
        raise ValueError('Invalid Mach-O load commands')
    offset, targets = header_size, []
    for _ in range(count):
        if offset + 8 > end:
            raise ValueError('Truncated Mach-O load command')
        command, size = struct.unpack_from(endian + 'II', data, offset)
        if size < 8 or offset + size > end:
            raise ValueError('Invalid Mach-O load command size')
        if command == 0x32:  # LC_BUILD_VERSION
            if size < 24:
                raise ValueError('Truncated LC_BUILD_VERSION')
            platform, minimum = struct.unpack_from(endian + 'II', data, offset + 8)
            if platform != 2:  # PLATFORM_IOS, excluding the simulator and Catalyst
                raise ValueError('A distribution bundle contains a non-iOS binary')
            targets.append((minimum >> 16, (minimum >> 8) & 255, minimum & 255))
        elif command == 0x25:  # LC_VERSION_MIN_IPHONEOS
            if size < 16:
                raise ValueError('Truncated LC_VERSION_MIN_IPHONEOS')
            minimum, = struct.unpack_from(endian + 'I', data, offset + 8)
            targets.append((minimum >> 16, (minimum >> 8) & 255, minimum & 255))
        offset += size
    if offset != end or len(targets) != 1:
        raise ValueError('Expected exactly one iOS deployment target per Mach-O slice')
    return targets


def bundle_versions(bundle):
    bundle = Path(bundle).resolve(strict=True)
    with (bundle / 'Info.plist').open('rb') as handle:
        info = plistlib.load(handle)
    executable = (bundle / info['CFBundleExecutable']).resolve(strict=True)
    if not executable.is_relative_to(bundle):
        raise ValueError('Bundle executable resolves outside its bundle')
    declared = version(info.get('MinimumOSVersion'))
    actual = max(_binary_targets(memoryview(executable.read_bytes())))
    return info, declared, actual


def check_bundle_versions(app, frameworks, repair=False):
    changed = set()
    _, app_minimum, app_binary = bundle_versions(app)
    if app_binary > app_minimum:
        raise RuntimeError('Application binary requires a newer iOS than its Info.plist declares')
    for framework, _ in frameworks:
        info, declared, actual = bundle_versions(framework)
        if actual > app_minimum or declared > app_minimum:
            raise RuntimeError('Framework requires a newer iOS than the application: ' + framework.name)
        if actual > declared:
            if not repair:
                raise RuntimeError('Framework MinimumOSVersion is below its Mach-O deployment target: '
                                   + framework.name)
            # Xcode's codeless-framework stub targets the app's deployment version,
            # while the copied static framework plist can retain an older version.
            # Raise the declaration to the binary's real requirement, never lower it.
            info['MinimumOSVersion'] = version_text(actual)
            with (framework / 'Info.plist').open('wb') as handle:
                plistlib.dump(info, handle, fmt=plistlib.FMT_BINARY)
            changed.add(framework)
            print(f'Prepared framework minimum iOS: {framework.name} '
                  f'{version_text(declared)} -> {version_text(actual)}', flush=True)
        print(f'Verified framework minimum iOS: {framework.name}; '
              f'plist={info["MinimumOSVersion"]}, binary={version_text(actual)}, '
              f'app={version_text(app_minimum)}', flush=True)
    return changed
