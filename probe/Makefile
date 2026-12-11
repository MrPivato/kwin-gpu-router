# SPDX-License-Identifier: MIT
CC ?= cc
PKG_CONFIG ?= pkg-config
WAYLAND_SCANNER ?= wayland-scanner
WAYLAND_PROTOCOLS_DIR ?= $(shell $(PKG_CONFIG) --variable=pkgdatadir wayland-protocols 2>/dev/null)
ifeq ($(WAYLAND_PROTOCOLS_DIR),)
WAYLAND_PROTOCOLS_DIR := /usr/share/wayland-protocols
endif

CFLAGS ?= -O2 -Wall -Wextra -Wpedantic
CPPFLAGS += $(shell $(PKG_CONFIG) --cflags wayland-client 2>/dev/null)
LDLIBS += $(shell $(PKG_CONFIG) --libs wayland-client 2>/dev/null) -lm

GENERATED = \
	xdg-shell-client-protocol.h \
	xdg-shell-protocol.c \
	presentation-time-client-protocol.h \
	presentation-time-protocol.c

.PHONY: all clean

all: fpsprobe

fpsprobe: fpsprobe.c $(GENERATED) xdg-shell-client-protocol.h presentation-time-client-protocol.h
	$(CC) $(CPPFLAGS) $(CFLAGS) -o $@ fpsprobe.c xdg-shell-protocol.c presentation-time-protocol.c $(LDLIBS)

xdg-shell-client-protocol.h xdg-shell-protocol.c:
	$(WAYLAND_SCANNER) client-header $(WAYLAND_PROTOCOLS_DIR)/stable/xdg-shell/xdg-shell.xml xdg-shell-client-protocol.h
	$(WAYLAND_SCANNER) private-code  $(WAYLAND_PROTOCOLS_DIR)/stable/xdg-shell/xdg-shell.xml xdg-shell-protocol.c

presentation-time-client-protocol.h presentation-time-protocol.c:
	$(WAYLAND_SCANNER) client-header $(WAYLAND_PROTOCOLS_DIR)/stable/presentation-time/presentation-time.xml presentation-time-client-protocol.h
	$(WAYLAND_SCANNER) private-code  $(WAYLAND_PROTOCOLS_DIR)/stable/presentation-time/presentation-time.xml presentation-time-protocol.c

clean:
	rm -f fpsprobe last.csv $(GENERATED)
