// Material role mapping adapted from Noctalia, MIT; see vendor/noctalia/LICENSE.
#include "cpp/cam/hct.h"
#include "cpp/dynamiccolor/dynamic_scheme.h"
#include "cpp/dynamiccolor/material_dynamic_colors.h"
#include "terminal.h"
#include <iomanip>
#include <iostream>
#include <stdexcept>
#include <map>
namespace mcu = material_color_utilities;
using Tokens = noctalia::theme::TokenMap;
uint32_t parseHex(const std::string& value) {
  if (value.size() != 7 || value[0] != '#' || value.find_first_not_of("0123456789abcdefABCDEF", 1) != std::string::npos)
    throw std::runtime_error("expected #RRGGBB");
  return 0xff000000U | std::stoul(value.substr(1), nullptr, 16);
}
double number(const char* value) {
  size_t used = 0; double result = std::stod(value, &used);
  if (value[used] || !std::isfinite(result)) throw std::runtime_error("expected finite number");
  return result;
}
void hex(uint32_t value) {
  std::cout << "\"#" << std::hex << std::setw(6) << std::setfill('0') << (value & 0xffffffU) << "\"" << std::dec;
}
void emit(Tokens tokens) {
  std::cout << "{"; bool first = true;
  for (const auto& [key, value] : std::map<std::string,uint32_t>(tokens.begin(),tokens.end())) {
    if (!first) std::cout << ",";
    first = false; std::cout << "\"" << key << "\":"; hex(value);
  }
  std::cout << "}";
}
Tokens roles(mcu::DynamicScheme& scheme) {
  Tokens tokens;
  tokens["primary"] = mcu::MaterialDynamicColors::Primary().GetArgb(scheme);
  tokens["on_primary"] = mcu::MaterialDynamicColors::OnPrimary().GetArgb(scheme);
  tokens["primary_container"] = mcu::MaterialDynamicColors::PrimaryContainer().GetArgb(scheme);
  tokens["on_primary_container"] = mcu::MaterialDynamicColors::OnPrimaryContainer().GetArgb(scheme);
  tokens["inverse_primary"] = mcu::MaterialDynamicColors::InversePrimary().GetArgb(scheme);
  tokens["surface_tint"] = mcu::MaterialDynamicColors::SurfaceTint().GetArgb(scheme);
  tokens["secondary"] = mcu::MaterialDynamicColors::Secondary().GetArgb(scheme);
  tokens["on_secondary"] = mcu::MaterialDynamicColors::OnSecondary().GetArgb(scheme);
  tokens["secondary_container"] = mcu::MaterialDynamicColors::SecondaryContainer().GetArgb(scheme);
  tokens["on_secondary_container"] = mcu::MaterialDynamicColors::OnSecondaryContainer().GetArgb(scheme);
  tokens["tertiary"] = mcu::MaterialDynamicColors::Tertiary().GetArgb(scheme);
  tokens["on_tertiary"] = mcu::MaterialDynamicColors::OnTertiary().GetArgb(scheme);
  tokens["tertiary_container"] = mcu::MaterialDynamicColors::TertiaryContainer().GetArgb(scheme);
  tokens["on_tertiary_container"] = mcu::MaterialDynamicColors::OnTertiaryContainer().GetArgb(scheme);
  tokens["error"] = mcu::MaterialDynamicColors::Error().GetArgb(scheme);
  tokens["on_error"] = mcu::MaterialDynamicColors::OnError().GetArgb(scheme);
  tokens["error_container"] = mcu::MaterialDynamicColors::ErrorContainer().GetArgb(scheme);
  tokens["on_error_container"] = mcu::MaterialDynamicColors::OnErrorContainer().GetArgb(scheme);
  tokens["surface"] = mcu::MaterialDynamicColors::Surface().GetArgb(scheme);
  tokens["on_surface"] = mcu::MaterialDynamicColors::OnSurface().GetArgb(scheme);
  tokens["surface_variant"] = mcu::MaterialDynamicColors::SurfaceVariant().GetArgb(scheme);
  tokens["on_surface_variant"] = mcu::MaterialDynamicColors::OnSurfaceVariant().GetArgb(scheme);
  tokens["surface_dim"] = mcu::MaterialDynamicColors::SurfaceDim().GetArgb(scheme);
  tokens["surface_bright"] = mcu::MaterialDynamicColors::SurfaceBright().GetArgb(scheme);
  tokens["surface_container_lowest"] = mcu::MaterialDynamicColors::SurfaceContainerLowest().GetArgb(scheme);
  tokens["surface_container_low"] = mcu::MaterialDynamicColors::SurfaceContainerLow().GetArgb(scheme);
  tokens["surface_container"] = mcu::MaterialDynamicColors::SurfaceContainer().GetArgb(scheme);
  tokens["surface_container_high"] = mcu::MaterialDynamicColors::SurfaceContainerHigh().GetArgb(scheme);
  tokens["surface_container_highest"] = mcu::MaterialDynamicColors::SurfaceContainerHighest().GetArgb(scheme);
  tokens["outline"] = mcu::MaterialDynamicColors::Outline().GetArgb(scheme);
  tokens["outline_variant"] = mcu::MaterialDynamicColors::OutlineVariant().GetArgb(scheme);
  tokens["shadow"] = mcu::MaterialDynamicColors::Shadow().GetArgb(scheme);
  tokens["scrim"] = mcu::MaterialDynamicColors::Scrim().GetArgb(scheme);
  tokens["inverse_surface"] = mcu::MaterialDynamicColors::InverseSurface().GetArgb(scheme);
  tokens["inverse_on_surface"] = mcu::MaterialDynamicColors::InverseOnSurface().GetArgb(scheme);
  tokens["background"] = mcu::MaterialDynamicColors::Background().GetArgb(scheme);
  tokens["on_background"] = mcu::MaterialDynamicColors::OnBackground().GetArgb(scheme);
  tokens["primary_fixed"] = mcu::MaterialDynamicColors::PrimaryFixed().GetArgb(scheme);
  tokens["primary_fixed_dim"] = mcu::MaterialDynamicColors::PrimaryFixedDim().GetArgb(scheme);
  tokens["on_primary_fixed"] = mcu::MaterialDynamicColors::OnPrimaryFixed().GetArgb(scheme);
  tokens["on_primary_fixed_variant"] = mcu::MaterialDynamicColors::OnPrimaryFixedVariant().GetArgb(scheme);
  tokens["secondary_fixed"] = mcu::MaterialDynamicColors::SecondaryFixed().GetArgb(scheme);
  tokens["secondary_fixed_dim"] = mcu::MaterialDynamicColors::SecondaryFixedDim().GetArgb(scheme);
  tokens["on_secondary_fixed"] = mcu::MaterialDynamicColors::OnSecondaryFixed().GetArgb(scheme);
  tokens["on_secondary_fixed_variant"] = mcu::MaterialDynamicColors::OnSecondaryFixedVariant().GetArgb(scheme);
  tokens["tertiary_fixed"] = mcu::MaterialDynamicColors::TertiaryFixed().GetArgb(scheme);
  tokens["tertiary_fixed_dim"] = mcu::MaterialDynamicColors::TertiaryFixedDim().GetArgb(scheme);
  tokens["on_tertiary_fixed"] = mcu::MaterialDynamicColors::OnTertiaryFixed().GetArgb(scheme);
  tokens["on_tertiary_fixed_variant"] = mcu::MaterialDynamicColors::OnTertiaryFixedVariant().GetArgb(scheme);
  tokens["source_color"] = scheme.SourceColorArgb();
  tokens["hover"] = tokens.at("tertiary");
  tokens["on_hover"] = tokens.at("on_tertiary");
  noctalia::theme::synthesizeTerminalPaletteTokens(tokens);
  return tokens;
}
int main(int argc, char** argv) {
  try {
    if (argc == 3 && std::string(argv[1]) == "hct") {
      mcu::Hct source(parseHex(argv[2]));
      std::cout << std::setprecision(17) << "[" << source.get_hue() << "," << source.get_chroma() << "," << source.get_tone() << "]\n";
    } else if (argc == 5 && std::string(argv[1]) == "tone") {
      hex(mcu::Hct(number(argv[2]),number(argv[3]),number(argv[4])).ToInt()); std::cout << "\n";
    } else if (argc == 17 && std::string(argv[1]) == "scheme") {
      const std::map<std::string,mcu::Variant> variants = {
        {"monochrome",mcu::Variant::kMonochrome},{"neutral",mcu::Variant::kNeutral},
        {"tonal-spot",mcu::Variant::kTonalSpot},{"vibrant",mcu::Variant::kVibrant},
        {"expressive",mcu::Variant::kExpressive},{"fidelity",mcu::Variant::kFidelity},
        {"content",mcu::Variant::kContent},{"rainbow",mcu::Variant::kRainbow},{"fruit-salad",mcu::Variant::kFruitSalad}
      };
      mcu::Hct source(parseHex(argv[2]));
      auto variant=variants.at(argv[3]); double contrast=number(argv[4]);
      if (contrast < -1 || contrast > 1) throw std::runtime_error("contrast outside [-1,1]");
      std::vector<mcu::TonalPalette> palettes;
      for (int i=5;i<17;i+=2) palettes.emplace_back(number(argv[i]),number(argv[i+1]));
      std::cout << "{";
      for (bool dark : {true,false}) {
        mcu::DynamicScheme scheme(source,variant,contrast,dark,palettes[0],palettes[1],palettes[2],palettes[3],palettes[4],palettes[5]);
        std::cout << (dark ? "\"dark\":" : ",\"light\":"); emit(roles(scheme));
      }
      std::cout << "}\n";
    } else throw std::runtime_error("expected hct, tone or scheme request");
  } catch (const std::exception& error) { std::cerr << error.what() << "\n"; return 1; }
}
