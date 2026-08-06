#include "vxlan.h"
#include <stddef.h>
#include <stdint.h>

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
    vxlan_decap_t d;
    vxlan_field_t fields[64];
    (void)vxlan_parse(data, size, 0, &d);
    (void)vxlan_describe(data, size, 0, fields, 64);
    (void)vxlan_describe(data, size, 4789, fields, 8);
    return 0;
}
