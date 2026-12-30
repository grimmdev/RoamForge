#include <algorithm>
#include <cstring>
#include <exception>
#include <map>
#include <string>

#define NANOSVG_IMPLEMENTATION
#include "nanosvg/nanosvg.h"

#include "libslic3r/Config.hpp"
#include "libslic3r/Format/STL.hpp"
#include "libslic3r/GCode/GCodeProcessor.hpp"
#include "libslic3r/Model.hpp"
#include "libslic3r/Print.hpp"
#include "libslic3r/PrintConfig.hpp"
#include "libslic3r/Utils.hpp"

#if defined(_WIN32)
#define RF_EXPORT __declspec(dllexport)
#else
#define RF_EXPORT __attribute__((visibility("default")))
#endif

static void write_err(char* buf, int buf_len, const std::string& msg) {
    if (!buf || buf_len <= 0) return;
    const size_t n = std::min(msg.size(), static_cast<size_t>(buf_len - 1));
    std::memcpy(buf, msg.data(), n);
    buf[n] = '\0';
}

extern "C" {

/// Slices a binary/ASCII STL file headlessly using OrcaSlicer's libslic3r core.
/// Returns 0 on success, non-zero error code on failure (with details in err_buf).
RF_EXPORT int rf_slice_stl(
    const char* stl_path,
    const char* out_gcode_path,
    const char** config_json_paths,
    int config_count,
    double plate_width,
    double plate_depth,
    const char* resources_dir,
    char* err_buf,
    int err_buf_len) {
    try {
        if (!stl_path || !out_gcode_path) {
            write_err(err_buf, err_buf_len, "stl_path and out_gcode_path are required");
            return 2;
        }

        if (resources_dir && resources_dir[0] != '\0') {
            Slic3r::set_resources_dir(resources_dir);
        }

        Slic3r::DynamicPrintConfig config = Slic3r::DynamicPrintConfig::full_print_config();
        for (int i = 0; i < config_count; ++i) {
            if (!config_json_paths || !config_json_paths[i]) continue;
            std::map<std::string, std::string> kv;
            std::string reason;
            config.load_from_json(
                config_json_paths[i],
                Slic3r::ForwardCompatibilitySubstitutionRule::EnableSilent,
                kv,
                reason);
        }

        Slic3r::Model model;
        if (!Slic3r::load_stl(stl_path, &model)) {
            write_err(err_buf, err_buf_len, std::string("Failed to load STL: ") + stl_path);
            return 3;
        }

        const double cx = (plate_width > 0.0 ? plate_width : 220.0) * 0.5;
        const double cy = (plate_depth > 0.0 ? plate_depth : 220.0) * 0.5;

        model.add_default_instances();
        for (Slic3r::ModelObject* obj : model.objects) {
            obj->ensure_on_bed();
            auto bb = obj->raw_bounding_box();
            Slic3r::Vec3d center = bb.center();
            for (Slic3r::ModelInstance* inst : obj->instances) {
                inst->set_offset(Slic3r::Vec3d(cx - center.x(), cy - center.y(), -bb.min.z()));
            }
        }

        Slic3r::Print print;
        print.apply(model, config);
        print.process();

        Slic3r::GCodeProcessorResult result;
        print.export_gcode(out_gcode_path, &result);
        return 0;
    } catch (const std::exception& e) {
        write_err(err_buf, err_buf_len, e.what());
        return 1;
    } catch (...) {
        write_err(err_buf, err_buf_len, "Unknown native slicer exception");
        return 1;
    }
}

RF_EXPORT const char* rf_slicer_version(void) {
    return "libslic3r-headless-v1";
}

} // extern "C"
