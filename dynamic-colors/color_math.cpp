// Color-space arithmetic only: no schemes, role names, palette or ANSI rules.
#include "cpp/cam/hct.h"
#include "cpp/cam/cam.h"
#include <cmath>
#include <iomanip>
#include <iostream>
#include <sstream>
#include <stdexcept>
#include <string>
namespace mcu = material_color_utilities;
uint32_t parseHex(const std::string& value) {
  if (value.size() != 7 || value[0] != '#' || value.find_first_not_of("0123456789abcdefABCDEF", 1) != std::string::npos)
    throw std::runtime_error("expected #RRGGBB");
  return 0xff000000U | std::stoul(value.substr(1), nullptr, 16);
}
int main() {
  std::cout << std::setprecision(17);
  std::string line;
  while (std::getline(std::cin, line)) {
    try {
      std::istringstream input(line); std::string operation, value;
      input >> operation;
      if (operation == "hct" || operation == "cam") {
        input >> value; const auto rgb = parseHex(value);
        if (operation == "hct") {
          mcu::Hct color(rgb);
          std::cout << "[" << color.get_hue() << "," << color.get_chroma() << "," << color.get_tone() << "]";
        } else {
          const auto cam = mcu::CamFromInt(rgb);
          std::cout << "[" << cam.jstar << "," << cam.astar << "," << cam.bstar << "]";
        }
      } else if (operation == "tone") {
        double hue, chroma, tone;
        if (!(input >> hue >> chroma >> tone) || !std::isfinite(hue) || !std::isfinite(chroma) || !std::isfinite(tone))
          throw std::runtime_error("invalid HCT coordinates");
        std::cout << "\"#" << std::hex << std::setw(6) << std::setfill('0')
          << (mcu::Hct(hue, chroma, tone).ToInt() & 0xffffffU) << "\"" << std::dec;
      } else throw std::runtime_error("unknown primitive");
      std::cout << "\n" << std::flush;
    } catch (const std::exception&) {
      std::cout << "{\"error\":\"invalid color-space request\"}\n" << std::flush;
    }
  }
}
