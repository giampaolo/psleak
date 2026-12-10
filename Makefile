# Shortcuts for various tasks (UNIX only).
# Everything runs from .venv, so run `make venv` first (requires uv).
# To use a specific Python version: `make venv PYTHON=python3.13`.
# You can set the variables below from the command line.

# Configurable
VENV ?= $(CURDIR)/.venv
PYTHON = $(if $(filter $(OS),Windows_NT),python,python3)
ARGS =

GROUP = dev
PYTHON_ENV_VARS = PYTHONWARNINGS=always PYTHONUNBUFFERED=1 PYTEST_DISABLE_PLUGIN_AUTOLOAD=1 PYTHONMALLOC=malloc

# put the venv first in PATH
ifeq ($(OS),Windows_NT)
export PATH := $(VENV)/Scripts;$(PATH)
else
export PATH := $(VENV)/bin:$(PATH)
endif

# Require .venv, else we'd silently use the system python3. (.DEFAULT is
# what bash completion runs.)
ifeq ($(shell test -d "$(VENV)" && echo 1),)
ifneq ($(filter-out .DEFAULT venv clean help,$(MAKECMDGOALS)),)
$(error $(VENV) is missing, run `make venv` first)
endif
endif

# if make is invoked with no arg, default to `make help`
.DEFAULT_GOAL := help
.PHONY: build test venv

# ===================================================================
# Install
# ===================================================================

clean:  ## Remove all build files.
	@rm -rfv `find . -name .venv -prune -o \( \
		-type d -name __pycache__ \
		-o -type f -name \*.bak \
		-o -type f -name \*.orig \
		-o -type f -name \*.pyc \
		-o -type f -name \*.pyd \
		-o -type f -name \*.pyo \
		-o -type f -name \*.rej \
		-o -type f -name \*.so \
		-o -type f -name \*.~ \
		-o -type f -name \*\$testfn \
		\) -print`
	@rm -rfv \
		*.core \
		*.egg-info \
		*\@psleak-* \
		.coverage \
		.failed-tests.txt \
		.pytest_cache \
		.ruff_cache/ \
		build/ \
		dist/ \
		docs/_build/ \
		htmlcov/ \
		pytest-cache-files* \
		wheelhouse

venv:  ## Create .venv if missing, install all deps (or GROUP=build|lint|test).
	test -d "$(VENV)" || uv venv --python $(PYTHON) --no-managed-python "$(VENV)"
	$(PYTHON_ENV_VARS) uv pip install --python "$(VENV)" --upgrade --group $(GROUP) --editable .

build:  ## Build the test extension
	$(PYTHON_ENV_VARS) $(PYTHON) tests/build_ext.py build_ext --inplace
	$(PYTHON_ENV_VARS) $(PYTHON) -c "import test_ext"  # make sure it actually worked

# ===================================================================
# Tests
# ===================================================================

test:  ## Run all tests.
	$(PYTHON_ENV_VARS) $(PYTHON) -m pytest $(ARGS)

test-parallel:  ## Run all tests in parallel.
	$(PYTHON_ENV_VARS) $(PYTHON) -m pytest -p xdist -n auto $(ARGS)

test-interface:
	$(PYTHON_ENV_VARS) $(PYTHON) -m pytest -k test_interface.py $(ARGS)

test-c-leaks:
	$(PYTHON_ENV_VARS) $(PYTHON) -m pytest -k test_c_leaks.py $(ARGS)

test-python-leaks:
	$(PYTHON_ENV_VARS) $(PYTHON) -m pytest -k test_python_leaks.py $(ARGS)

test-algo:
	$(PYTHON_ENV_VARS) $(PYTHON) -m pytest -k test_algo.py $(ARGS)

ci-test:
	$(MAKE) build
	# Run parallel on purpose: to surface problems we may not have in serial
	# execution.
	$(MAKE) test-parallel

coverage:  ## Run test coverage.
	rm -rf .coverage htmlcov
	$(PYTHON_ENV_VARS) $(PYTHON) -m coverage run -m pytest --ignore=tests/ $(ARGS)
	$(PYTHON) -m coverage report
	@echo "writing results to htmlcov/index.html"
	$(PYTHON) -m coverage html
	$(PYTHON) -m webbrowser -t htmlcov/index.html

# ===================================================================
# Linters
# ===================================================================

# Return a shell pipeline that outputs one file per line. Uses
# $(FILES) if set, else "git ls-files" with given pattern(s).
_ls = $(if $(FILES), printf '%s\n' $(FILES), git ls-files $(1)) | sed 's/.*/"&"/'

ruff:  ## Run ruff linter.
	@$(call _ls,'*.py') | xargs $(PYTHON) -m ruff check --output-format=concise

black:  ## Run black formatter.
	@$(call _ls,'*.py') | xargs $(PYTHON) -m black --check --safe

lint-c:  ## Run C linter.
	@$(call _ls,'*.c' '*.h') | xargs -P0 -I{} clang-format --dry-run --Werror {}

lint-toml:  ## Run linter for pyproject.toml.
	@$(call _ls,'*.toml') | xargs toml-sort --check

lint-all:  ## Run all linters
	$(MAKE) black
	$(MAKE) ruff
	$(MAKE) lint-c
	$(MAKE) lint-toml
	$(MAKE) lint-rst

# ===================================================================
# Fixers
# ===================================================================

fix-black:
	@$(call _ls,'*.py') | xargs $(PYTHON) -m black

fix-ruff:
	@$(call _ls,'*.py') | xargs $(PYTHON) -m ruff check --fix --output-format=concise $(ARGS)

fix-c:
	@$(call _ls,'*.c' '*.h') | xargs -P0 -I{} clang-format -i {}  # parallel exec

fix-toml:  ## Fix pyproject.toml
	@$(call _ls,'*.toml') | xargs toml-sort

lint-rst:  ## Run linter for .rst files.
	@$(call _ls,'*.rst') | xargs rstcheck

fix-all:  ## Run all code fixers.
	$(MAKE) fix-ruff
	$(MAKE) fix-black
	$(MAKE) fix-toml

# ===================================================================
# Distribution
# ===================================================================

generate-manifest:  ## Generate MANIFEST.in file
	@git ls-files | grep -v -E '^\.github/|^\.gitignore' | sed 's/^/include /' > MANIFEST.in

sdist:  ## Create a .tar.gz distribution.
	$(MAKE) clean
	$(MAKE) generate-manifest
	$(PYTHON) -m build --sdist

check-sdist:  ## Check sanity of source distribution.
	$(PYTHON) -m validate_pyproject -v pyproject.toml
	$(PYTHON) -m twine check --strict dist/*.tar.gz

git-tag-release:  ## Git-tag a new release.
	git tag -a release-`python3 -c "import importlib.metadata; print(importlib.metadata.version('psleak'))"` -m `git rev-list HEAD --count`:`git rev-parse --short HEAD`
	git push --follow-tags

pre-release:  ## Upload a new release.
	$(MAKE) clean
	$(MAKE) sdist
	$(MAKE) check-sdist
	$(MAKE) venv
	$(PYTHON) -c "import psleak"
	@$(PYTHON) -c \
		"import requests, sys, importlib.metadata; \
		from packaging.version import parse; \
		ver = importlib.metadata.version('psleak'); \
		res = requests.get('https://pypi.org/pypi/psleak/json', timeout=5); \
		versions = sorted(res.json()['releases'], key=parse, reverse=True); \
		sys.exit('version %r already exists on PYPI' % ver) if ver in versions else 0"

release:  ## Upload a new release.
	$(MAKE) pre-release
	$(PYTHON) -m twine upload $(if $(PYPIRC),--config-file "$(PYPIRC)") dist/*.tar.gz
	$(MAKE) git-tag-release

# ===================================================================
# Misc
# ===================================================================

help: ## Display callable targets.
	@awk -F':.*?## ' '/^[a-zA-Z0-9_.-]+:.*?## / {printf "\033[36m%-24s\033[0m %s\n", $$1, $$2}' $(MAKEFILE_LIST) | sort
