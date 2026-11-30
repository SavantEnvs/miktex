// libFuzzer harness for MiKTeX's package archive extractors (MiKTeX::Archive::Extractor), the code
// mpm runs on the packages it downloads: the tar member parser (TarExtractor, shared by the
// .tar.bz2/.tar.lzma/.tar.xz extractors) and the cabinet extractor (CabExtractor, libmspack).
// Input: byte 0 picks the archive type (even: tar, odd: cab), the rest is the archive.
// The compressed tar types are not dispatched: they decompress on a second thread through a
// MiKTeX Pipe, and on a corrupt stream TarExtractor::Read waits in Pipe::Read forever (an upstream
// hang that nearly every mutated input hits), which would leave the fuzzer timing out on every exec. Each input is written to its own
// mkdtemp() scratch dir under $TMPDIR and extracted there with makeDirectories=false (the extractor
// then drops every directory part of an entry name, so nothing is written outside the scratch dir);
// the dir is removed after every input, so no state survives between inputs.
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <exception>
#include <filesystem>
#include <memory>
#include <string>

#include <unistd.h>

#include <miktex/Archive/Extractor>
#include <miktex/Core/Exceptions>
#include <miktex/Util/PathName>

using namespace MiKTeX::Archive;
using MiKTeX::Util::PathName;

static const ArchiveFileType kTypes[] = {
  ArchiveFileType::Tar, ArchiveFileType::MSCab,
};

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size)
{
  if (size < 1)
  {
    return -1;
  }
  ArchiveFileType type = kTypes[data[0] % (sizeof(kTypes) / sizeof(kTypes[0]))];
  const char* tmp = getenv("TMPDIR");
  std::string tmpl = std::string(tmp != nullptr && *tmp != 0 ? tmp : "/tmp") + "/miktex-extract-XXXXXX";
  if (mkdtemp(&tmpl[0]) == nullptr)
  {
    return 0;
  }
  std::filesystem::path scratch(tmpl);
  std::filesystem::path in = scratch / "input";
  std::filesystem::path out = scratch / "out";
  std::filesystem::create_directory(out);
  if (FILE* f = fopen(in.c_str(), "wb"))
  {
    fwrite(data + 1, 1, size - 1, f);
    fclose(f);
    try
    {
      std::unique_ptr<Extractor> extractor = Extractor::New(type);
      extractor->Extract(PathName(in.string()), PathName(out.string()), false);
    }
    catch (const MiKTeX::Core::MiKTeXException&)
    {
    }
    catch (const std::exception&)
    {
    }
  }
  std::error_code ec;
  std::filesystem::remove_all(scratch, ec);
  return 0;
}
