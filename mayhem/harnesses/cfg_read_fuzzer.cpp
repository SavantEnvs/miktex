// libFuzzer harness for MiKTeX's INI/config parser: MiKTeX::Core::Cfg::Read(std::istream&).
// Every input gets a fresh Cfg object; parse errors surface as MiKTeXException and are expected.
#include <cstddef>
#include <cstdint>
#include <exception>
#include <memory>
#include <sstream>
#include <string>

#include <miktex/Core/Cfg.h>
#include <miktex/Core/Exceptions.h>

using namespace MiKTeX::Core;

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size)
{
  std::string text(reinterpret_cast<const char*>(data), size);
  std::istringstream reader(text);
  try
  {
    std::unique_ptr<Cfg> cfg = Cfg::Create();
    cfg->Read(reader);
    size_t n = 0;
    for (const auto& key : *cfg)
    {
      for (const auto& value : *key)
      {
        n += value->GetName().size();
        n += value->AsString().size();
      }
    }
    (void)cfg->GetDigest();
    (void)n;
  }
  catch (const MiKTeXException&)
  {
  }
  catch (const std::exception&)
  {
  }
  return 0;
}
