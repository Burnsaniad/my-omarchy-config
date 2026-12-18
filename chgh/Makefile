VERSION ?= 0.1.0
BINARY := chgh
INSTALL_DIR := $(HOME)/.local/bin
LDFLAGS := -s -w -X chgh/internal/ui.Version=$(VERSION)

.PHONY: build install test clean

build:
	CGO_ENABLED=0 go build -ldflags="$(LDFLAGS)" -o $(BINARY) .

install: build
	@mkdir -p "$(INSTALL_DIR)"
	@install -m 755 $(BINARY) "$(INSTALL_DIR)/$(BINARY)"
	@echo "Installed $(BINARY) -> $(INSTALL_DIR)/$(BINARY)"
	@case ":$(PATH):" in \
		*":$(INSTALL_DIR):"*) ;; \
		*) echo "WARNING: $(INSTALL_DIR) is not in your PATH" ;; \
	esac

test:
	go test -v ./...

clean:
	rm -f $(BINARY)
