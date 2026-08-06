package capture

/*
#cgo CFLAGS:  -I${SRCDIR}/../../datapath/libvxlan/include
#cgo LDFLAGS: -L${SRCDIR}/../../datapath/libvxlan -lvxlan
#include "vxlan.h"
#include <stdlib.h>
*/
import "C"

import (
	"fmt"
	"strings"
	"unsafe"

	"github.com/sayakawaii/overlay-lab/server/model"
)

var layerDisplay = map[string]string{
	"eth.outer":   "Ethernet (outer)",
	"ip.outer":    "IPv4 (outer)",
	"udp.outer":   "UDP (outer)",
	"vxlan":       "VXLAN",
	"eth.inner":   "Ethernet (inner)",
	"ip.inner":    "IPv4 (inner)",
	"icmp.inner":  "ICMPv4 (inner)",
}

func describeFrame(data []byte) ([]model.Layer, *uint32, string, error) {
	if len(data) == 0 {
		return nil, nil, "empty", fmt.Errorf("empty frame")
	}

	const maxFields = 64
	fields := make([]C.vxlan_field_t, maxFields)
	var ptr *C.uint8_t
	if len(data) > 0 {
		ptr = (*C.uint8_t)(unsafe.Pointer(&data[0]))
	}
	n := int(C.vxlan_describe(ptr, C.size_t(len(data)), 0, &fields[0], C.size_t(maxFields)))
	if n < 0 {
		st := C.vxlan_status_t(n)
		return nil, nil, C.GoString(C.vxlan_strerror(st)), fmt.Errorf("%s", C.GoString(C.vxlan_strerror(st)))
	}

	layers := aggregateLayers(fields[:n])
	var vni *uint32
	for i := 0; i < n; i++ {
		if C.GoString(&fields[i].name[0]) == "VNI" {
			var v uint32
			_, _ = fmt.Sscanf(C.GoString(&fields[i].value[0]), "%d", &v)
			vni = &v
			break
		}
	}
	summary := "VXLAN"
	if vni != nil {
		summary = fmt.Sprintf("VXLAN VNI=%d", *vni)
	}
	// Enrich with inner IPs if present
	var sip, dip string
	for _, l := range layers {
		if l.Name == "IPv4 (inner)" {
			for _, f := range l.Fields {
				if f.Name == "SrcIP" {
					sip = f.Value
				}
				if f.Name == "DstIP" {
					dip = f.Value
				}
			}
		}
	}
	if sip != "" && dip != "" {
		summary = fmt.Sprintf("%s %s→%s", summary, sip, dip)
	}
	return layers, vni, summary, nil
}

func aggregateLayers(cfields []C.vxlan_field_t) []model.Layer {
	var layers []model.Layer
	var cur *model.Layer
	var curKey string

	for i := range cfields {
		key := C.GoString(&cfields[i].layer[0])
		name := C.GoString(&cfields[i].name[0])
		val := C.GoString(&cfields[i].value[0])
		desc := C.GoString(&cfields[i].desc[0])
		off := int(cfields[i].offset)
		length := int(cfields[i].length)

		if key != curKey {
			display := layerDisplay[key]
			if display == "" {
				display = key
			}
			layers = append(layers, model.Layer{Name: display, Offset: off, Length: 0})
			cur = &layers[len(layers)-1]
			curKey = key
		}
		cur.Fields = append(cur.Fields, model.Field{
			Name: name, Value: val, Offset: off, Length: length, Description: desc,
		})
		end := off + length
		if cur.Length == 0 {
			cur.Offset = off
			cur.Length = length
		} else {
			start := cur.Offset
			if off < start {
				start = off
			}
			if end > start+cur.Length {
				cur.Length = end - start
			}
			cur.Offset = start
		}
	}
	_ = strings.Builder{}
	return layers
}
