#include <Python.h>
#include <mach-o/dyld.h>
#include <libgen.h>
#include <limits.h>
#include <stdlib.h>
#include <locale.h>

int main(void) {
    char path[PATH_MAX], resolved[PATH_MAX], part[PATH_MAX];
    uint32_t len = sizeof(path);
    if (_NSGetExecutablePath(path, &len) || !realpath(path, resolved))
        return 1;
    char *folder = dirname(resolved);
    PyPreConfig pre;
    PyPreConfig_InitIsolatedConfig(&pre);
    pre.utf8_mode = 1;
    if (PyStatus_Exception(Py_PreInitialize(&pre)))
        return 1;
    PyConfig cfg;
    PyConfig_InitIsolatedConfig(&cfg);
    cfg.site_import = 0;
    cfg.write_bytecode = 0;
    cfg.module_search_paths_set = 1;
    cfg.install_signal_handlers = 0;
    const char *dirs[] = {"../Frameworks", "../Resources/stdlib.zip", "../Resources/FontTools.zip",
                          "../Resources/FontPlan.zip", NULL};
    for (int i = 0; dirs[i]; i++) {
        if (snprintf(part, sizeof(part), "%s/%s", folder, dirs[i]) >= sizeof(part))
            return 1;
        wchar_t *dir = Py_DecodeLocale(part, NULL);
        if (!dir || PyStatus_Exception(PyWideStringList_Append(&cfg.module_search_paths, dir)))
            return 1;
        PyMem_RawFree(dir);
    }
    PyStatus status = Py_InitializeFromConfig(&cfg);
    PyConfig_Clear(&cfg);
    if (PyStatus_Exception(status))
        return 1;
    int result = PyRun_SimpleString("import FontPlan; FontPlan.main()");
    if (Py_FinalizeEx() < 0)
        return 1;
    return result != 0;
}
