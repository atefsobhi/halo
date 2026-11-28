#!/bin/bash
# Drive the running Halo from the terminal: ./scripts/notch.sh home|shelf|clipboard|timer|notes|close
osascript -l JavaScript -e "ObjC.import('Foundation'); \$.NSDistributedNotificationCenter.defaultCenter.postNotificationNameObjectUserInfoDeliverImmediately('app.halo.debug', '${1:-home}', \$(), true)" >/dev/null
