.PHONY: help install dock-preview dock-apply dock-restore disk-tidy-install disk-tidy-uninstall test-brewfile test-zsh test test-unit clean

# Default target
help:
	@echo "Available targets:"
	@echo "  make install        - Run the full dotfiles installation"
	@echo "  make dock-preview   - Preview Dock configuration changes (dry-run)"
	@echo "  make dock-apply     - Apply Dock configuration"
	@echo "  make dock-restore   - Restore Dock to macOS defaults"
	@echo "  make disk-tidy-install   - Schedule weekly cache cleanup (launchd)"
	@echo "  make disk-tidy-uninstall - Remove the weekly cache cleanup"
	@echo "  make test           - Run all tests"
	@echo "  make test-unit      - Run unit tests (bats)"
	@echo "  make test-brewfile  - Validate Brewfile syntax"
	@echo "  make test-zsh       - Syntax check zsh configuration"
	@echo "  make clean          - Remove temporary installation directory"

# Run the full installation
install:
	@echo "Running dotfiles installation..."
	@bash install.sh

# Preview Dock configuration changes
dock-preview:
	@echo "Previewing Dock configuration..."
	@bash scripts/configure-dock.sh --dry-run

# Apply Dock configuration
dock-apply:
	@echo "Applying Dock configuration..."
	@bash scripts/configure-dock.sh

# Restore Dock to macOS defaults
dock-restore:
	@echo "Restoring Dock to macOS defaults..."
	@bash scripts/restore-dock.sh

# Weekly cache cleanup when free disk space is low (scripts/disk-tidy.sh)
DISK_TIDY_PLIST := $(HOME)/Library/LaunchAgents/com.dotfiles.disk-tidy.plist

DISK_TIDY_BIN := $(HOME)/.local/bin/disk-tidy.sh

# Copies the script out of the repo, so `make clean` does not break the job.
disk-tidy-install:
	@mkdir -p $(HOME)/Library/LaunchAgents $(HOME)/.local/bin
	@install -m 755 scripts/disk-tidy.sh $(DISK_TIDY_BIN)
	@sed "s|__HOME__|$(HOME)|g" scripts/disk-tidy.plist > $(DISK_TIDY_PLIST)
	@launchctl bootout gui/$$(id -u) $(DISK_TIDY_PLIST) 2>/dev/null || true
	@launchctl bootstrap gui/$$(id -u) $(DISK_TIDY_PLIST)
	@echo "✓ disk-tidy scheduled (Mondays 10:00). Log: ~/Library/Logs/disk-tidy.log"

disk-tidy-uninstall:
	@launchctl bootout gui/$$(id -u) $(DISK_TIDY_PLIST) 2>/dev/null || true
	@rm -f $(DISK_TIDY_PLIST) $(DISK_TIDY_BIN)
	@echo "✓ disk-tidy removed"

# Validate Brewfile syntax
test-brewfile:
	@echo "Validating Brewfile..."
	@if [ -f ~/.Brewfile ]; then \
		brew bundle check --global; \
	else \
		echo "Error: ~/.Brewfile not found. Run 'make install' first."; \
		exit 1; \
	fi

# Syntax check zsh configuration
test-zsh:
	@echo "Checking zsh configuration syntax..."
	@if [ -f ~/.zshrc ]; then \
		zsh -n ~/.zshrc && echo "✓ .zshrc syntax is valid"; \
	else \
		echo "Error: ~/.zshrc not found. Run 'make install' first."; \
		exit 1; \
	fi

# Run all tests
test: test-unit
	@echo "✓ All tests passed"

# Run unit tests (bats)
test-unit:
	@echo "Running unit tests..."
	@if command -v bats >/dev/null 2>&1; then \
		bats tests/install.bats tests/disk-tidy.bats; \
	else \
		echo "Error: bats not found. Install with 'brew install bats-core'"; \
		exit 1; \
	fi

# Clean up temporary installation directory
clean:
	@echo "Cleaning up..."
	@rm -rf ~/.dotfiles
	@echo "✓ Removed ~/.dotfiles directory"
