"""Ends with code 3 when CKAN or one of its plugins has database changes to make."""
import sys

from ckan.cli import CKANConfigLoader
from ckan.config.middleware import make_app
from chart_lib import INI, say

make_app(CKANConfigLoader(INI).get_config())
from ckan import model   # noqa: E402
from ckan.cli.db import _get_pending_plugins   # noqa: E402

model.repo.setup_migration_version_control()
now = str(model.repo.current_version())
plugins = _get_pending_plugins()
say('database changes: core at', now + (', plugins ' + ', '.join(plugins) if plugins else ''))
sys.exit(0 if now.endswith('(head)') and not plugins else 3)
