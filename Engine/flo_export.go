package main

/*
#include <stdint.h>
#include <stdlib.h>
typedef void (*flo_output)(const uint8_t *data, int32_t length);
typedef void (*flo_notice)(const char *title, const char *body);
typedef void (*flo_wall)(const char *routes);
static inline void flo_route(flo_wall f, const char *routes) { f(routes); }
static inline void flo_tell(flo_notice f, const char *title, const char *body) { f(title, body); }
static inline void flo_call(flo_output f, const uint8_t *data, int32_t length) { f(data, length); }
*/
import "C"

import "unsafe"

//export FloStart
func FloStart(config *C.char) *C.char {
	if err := floStart([]byte(C.GoString(config))); err != nil {
		return C.CString(err.Error())
	}
	return nil
}

//export FloStop
func FloStop() { floStop() }

//export FloCommand
func FloCommand(command *C.char) *C.char {
	return C.CString(string(floCommand([]byte(C.GoString(command)))))
}

//export FloPacket
func FloPacket(data *C.uint8_t, length C.int32_t, output C.flo_output) {
	floHandlePacket(C.GoBytes(unsafe.Pointer(data), C.int(length)), func(out []byte) {
		C.flo_call(output, (*C.uint8_t)(unsafe.Pointer(&out[0])), C.int32_t(len(out)))
	})
}

//export FloNotice
func FloNotice(notice C.flo_notice) {
	send := func(title, body string) {
		t, b := C.CString(title), C.CString(body)
		defer C.free(unsafe.Pointer(t))
		defer C.free(unsafe.Pointer(b))
		C.flo_tell(notice, t, b)
	}
	floNotice.Store(&send)
}

// FloWall donne la fonction qui applique les routes. Les routes en cours se lisent avec la commande « routes ».
//
//export FloWall
func FloWall(wall C.flo_wall) {
	send := func(routes string) {
		text := C.CString(routes)
		defer C.free(unsafe.Pointer(text))
		C.flo_route(wall, text)
	}
	floRouter.Store(&send)
}

//export FloFree
func FloFree(text *C.char) { C.free(unsafe.Pointer(text)) }
