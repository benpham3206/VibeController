#include "MultitouchSupportShim.h"
#include <sandbox.h>

// App Sandbox restricts the desktop control required here. Apply only a
// process-local IP restriction, before AppKit or any input monitors start.
int restrictDirectNetworking(void) {
    char *error = NULL;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    int status = sandbox_init("(version 1)(allow default)"
                              "(deny network* (remote ip) (local ip))", 0, &error);
    if (error) sandbox_free_error(error);
#pragma clang diagnostic pop
    return status;
}
