"""Exercise the Mac installer with signed fixtures and isolated application directories."""
import plistlib
import shutil
import subprocess
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parents[1]
bundle = "app.local.pdfstudio.arm64"


def fixture(app, version, identifier=bundle):
    contents = app / "Contents"
    (contents / "MacOS").mkdir(parents=True)
    shutil.copy("/usr/bin/true", contents / "MacOS/PDFStudio")
    (contents / "Info.plist").write_bytes(plistlib.dumps(dict(
        CFBundleIdentifier=identifier, CFBundleExecutable="PDFStudio",
        CFBundlePackageType="APPL", CFBundleShortVersionString=version, CFBundleVersion="11")))
    subprocess.run(["codesign", "-fs", "-", str(app)], check=True, stderr=subprocess.PIPE)


with tempfile.TemporaryDirectory(suffix=".noindex") as temp:
    work = Path(temp)
    source = work / "source.app"
    system = work / "System"
    personal = work / "Personal"
    system.mkdir()
    personal.mkdir()
    swift = (root / "Design/InstallLocal.swift").read_text()
    for old, new in [
        ('"/Applications"', '"System"'),
        ('files.homeDirectoryForCurrentUser.appendingPathComponent("Applications")',
         'URL(fileURLWithPath: "Personal", isDirectory: true)'),
        ('"/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"',
         '"/usr/bin/true"'),
        ('try files.trashItem(at: app, resultingItemURL: nil)',
         'try files.moveItem(at: app, to: app.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + app.lastPathComponent + ".bak"))'),
        ('try verify(target, against: source)\n    } catch',
         'try verify(target, against: source)\n        if files.fileExists(atPath: "fail") { throw InstallError("rollback") }\n    } catch')
    ]:
        assert swift.count(old) == 1, old
        swift = swift.replace(old, new)
    (work / "main.swift").write_text(swift)
    subprocess.run(["xcrun", "swiftc", "main.swift", "-o", "install"], cwd=work, check=True)

    def install(error=None):
        result = subprocess.run(["./install", str(source)], cwd=work, capture_output=True, text=True)
        assert (result.returncode == 0 if error is None else
                result.returncode != 0 and error in result.stderr), result

    target = system / "页边屿.app"
    old = system / "PDF Studio.app"
    other = personal / "PDF Studio.app"
    copy = personal / "副本.app"
    fixture(source, "2.1.0")
    fixture(old, "2.0.0")
    fixture(other, "1.0", "org.example.other")
    (system / "link.app").symlink_to(source)
    install()
    assert target.exists() and not old.exists() and other.exists() and (system / "link.app").is_symlink()
    fixture(copy, "2.1.0")
    install()
    assert not copy.exists() and target.exists()
    fixture(copy, "2.10.0")
    install("阻止降级")
    assert copy.exists()
    shutil.rmtree(copy)
    fixture(copy, "2.0")
    shutil.rmtree(source)
    fixture(source, "2.2.0")
    (work / "fail").touch()
    install("rollback")
    assert copy.exists() and (target / "Contents/Info.plist").read_bytes() != (source / "Contents/Info.plist").read_bytes()
    (work / "fail").unlink()
    install()
    assert not copy.exists() and (target / "Contents/Info.plist").read_bytes() == (source / "Contents/Info.plist").read_bytes()
    print("PASS migration, unrelated app, symlink, equal version, downgrade, rollback and upgrade")
