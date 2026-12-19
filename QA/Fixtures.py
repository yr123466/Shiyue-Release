"""Generate tiny synthetic files for import and restore tests. No user documents."""
from pathlib import Path
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED, ZIP_STORED

fixtures = Path(__file__).resolve().parents[1] / 'Tests' / 'Fixtures'
fixtures.mkdir(parents=True, exist_ok=True)

def package(name, entries, compression):
    with ZipFile(fixtures / name, 'w') as archive:
        for path, body in entries.items():
            entry = ZipInfo(path, (2026, 1, 1, 0, 0, 0))
            archive.writestr(entry, body.encode('utf-8'), compress_type=compression)

# Leave the text uncompressed to exercise the corrupted-entry CRC test.
package('book.epub', {
    'mimetype': 'application/epub+zip',
    'META-INF/container.xml': '<container><rootfiles><rootfile full-path="OPS/book.opf"/></rootfiles></container>',
    'OPS/book.opf': '''<package xmlns:dc="http://purl.org/dc/elements/1.1/">
      <metadata><dc:title>潮汐</dc:title><dc:creator>拾阅</dc:creator></metadata>
      <manifest><item id="b" href="last.xhtml"/><item id="a" href="first%20page.xhtml"/></manifest>
      <spine><itemref idref="a"/><itemref idref="b"/></spine></package>''',
    'OPS/last.xhtml': '<html><body><h2>返航</h2><p>潮水落下，渔船靠岸。</p></body></html>',
    'OPS/first page.xhtml': '<html><head><title>试读</title></head><body><h1>清晨</h1><script>ignored</script><p>船&nbsp;离开了。</p></body></html>',
}, ZIP_STORED)

package('letter.docx', {
    '[Content_Types].xml': '''<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
      <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
      <Default Extension="xml" ContentType="application/xml"/>
      <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
    </Types>''',
    '_rels/.rels': '''<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
      <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
    </Relationships>''',
    'word/document.xml': '''<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
      <w:body>
        <w:p><w:r><w:t>第一章 试读</w:t></w:r></w:p>
        <w:p><w:r><w:t>湖边的信</w:t></w:r></w:p>
      </w:body>
    </w:document>''',
}, ZIP_DEFLATED)
