"""Repackage the published .NET updater with the verified 1.0.28 ZIP.

Run with Python and dnfile/pefile installed. The installer UI, backup, file
protection, process shutdown and restart logic are preserved from 1.0.27.
No CIL instructions, metadata offsets or existing section RVAs are moved.
"""
import hashlib
import io
import json
from pathlib import Path
import struct
import zipfile

import dnfile
import pefile


ROOT = Path(__file__).resolve().parents[2]
TEMPLATE = ROOT / 'updates/PharmaLog_Guncelleme_1.0.27.exe'
PACKAGE = ROOT / 'updates/pharmalog-1.0.28.zip'
OUTPUT = ROOT / 'updates/PharmaLog_Guncelleme_1.0.28.exe'


def align(value, alignment):
    return (value + alignment - 1) // alignment * alignment


def main():
    original = TEMPLATE.read_bytes()
    before = dnfile.dnPE(data=original)
    package = PACKAGE.read_bytes()
    expected_hash = (PACKAGE.with_suffix('.sha256')).read_text().split()[0]
    assert hashlib.sha256(package).hexdigest() == expected_hash
    assert not before.OPTIONAL_HEADER.DATA_DIRECTORY[4].VirtualAddress, 'Signed template requires rebuilding/signing'
    assert not before.net.struct.StrongNameSignatureSize
    assert len(before.net.resources) == 1
    assert str(before.net.resources[0].name) == 'payload.zip'
    assert before.net.mdtables.ManifestResource.rows[0].Offset == 0
    assert before.net.resources[0].data == (ROOT / 'updates/pharmalog-1.0.27.zip').read_bytes()
    with zipfile.ZipFile(io.BytesIO(package)) as archive:
        assert archive.testzip() is None
        assert json.loads(archive.read('pharmalog_version.json'))['version'] == '1.0.28'

    # Same-length replacements retain every .NET string/metadata heap offset.
    updated = original.replace(b'1.0.27', b'1.0.28').replace(
        '1.0.27'.encode('utf-16le'), '1.0.28'.encode('utf-16le'))
    image = pefile.PE(data=updated)
    last = image.sections[-1]
    assert last.Name.rstrip(b'\0') == b'.reloc'
    assert last.PointerToRawData + last.SizeOfRawData == len(updated), 'Unexpected overlay'
    assert last.Misc_VirtualSize <= last.SizeOfRawData
    old_raw_size = last.SizeOfRawData

    # Extend the last section without moving the existing relocation table.
    # Its relocation directory retains its original RVA and bounded size.
    # Keep the section resident: the CLR now reads its managed resource here.
    resource_rva = last.VirtualAddress + old_raw_size
    resource = struct.pack('<I', len(package)) + package
    virtual_size = old_raw_size + len(resource)
    last.Misc_VirtualSize = virtual_size
    last.SizeOfRawData = align(virtual_size, image.OPTIONAL_HEADER.FileAlignment)
    last.Characteristics = 0x40000040  # initialized data, readable, non-discardable
    image.OPTIONAL_HEADER.SizeOfImage = align(
        last.VirtualAddress + virtual_size, image.OPTIONAL_HEADER.SectionAlignment)
    image.OPTIONAL_HEADER.SizeOfInitializedData += last.SizeOfRawData - old_raw_size
    image.set_dword_at_offset(before.net.struct.get_field_absolute_offset('ResourcesRva'), resource_rva)
    image.set_dword_at_offset(before.net.struct.get_field_absolute_offset('ResourcesSize'), len(resource))
    result = bytearray(image.write())
    result.extend(resource)
    result.extend(b'\0' * (last.SizeOfRawData - virtual_size))
    final = pefile.PE(data=bytes(result))
    final.OPTIONAL_HEADER.CheckSum = final.generate_checksum()
    OUTPUT.write_bytes(final.write())

    # Parse the result independently, including the CLR resource indirection.
    check = dnfile.dnPE(OUTPUT)
    assert check.verify_checksum()
    assert check.net.resources[0].data == package
    assert str(check.net.resources[0].name) == 'payload.zip'
    assert check.net.struct.EntryPointTokenOrRva == before.net.struct.EntryPointTokenOrRva
    assert check.OPTIONAL_HEADER.AddressOfEntryPoint == before.OPTIONAL_HEADER.AddressOfEntryPoint
    assert check.net.struct.MetaDataRva == before.net.struct.MetaDataRva
    assert check.OPTIONAL_HEADER.DATA_DIRECTORY[5].VirtualAddress == before.OPTIONAL_HEADER.DATA_DIRECTORY[5].VirtualAddress
    for old_section, new_section in zip(before.sections, check.sections):
        assert old_section.VirtualAddress == new_section.VirtualAddress
        assert old_section.PointerToRawData == new_section.PointerToRawData
    old_methods = [r.Rva for r in before.net.mdtables.MethodDef.rows]
    new_methods = [r.Rva for r in check.net.mdtables.MethodDef.rows]
    assert old_methods == new_methods
    assert b'1.0.28' in OUTPUT.read_bytes()
    assert '1.0.28'.encode('utf-16le') in OUTPUT.read_bytes()
    digest = hashlib.sha256(OUTPUT.read_bytes()).hexdigest()
    OUTPUT.with_suffix('.exe.sha256').write_text(f'{digest}  {OUTPUT.name}\n')
    print(f'EXE verified: {OUTPUT.name}, {OUTPUT.stat().st_size} bytes')
    print(f'Embedded payload SHA256: {hashlib.sha256(package).hexdigest()}')
    print(f'EXE SHA256: {digest}')


if __name__ == '__main__':
    main()
