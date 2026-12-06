"""Corroborate a near-range acceleration pulse in the fake-only bench demo."""
from datetime import timedelta
import math


POSE_TIME = timedelta(milliseconds=200)
IMPACT_TIMEOUT = timedelta(seconds=1)
STABLE_DOT = math.cos(math.radians(12))
CHANGED_DOT = math.cos(math.radians(35))


def _dot(a, b):
    return sum(x * y for x, y in zip(a, b))


class BLEBenchImpact:
    def __init__(self):
        self.pose = self.pose_since = self.impact = None

    def observe(self, timestamp, values, *, near_acceleration=False):
        if self.impact is not None and timestamp - self.impact[0] > IMPACT_TIMEOUT:
            self.impact = None
        if values is None:
            if (self.impact is None and near_acceleration and self.pose is not None
                    and timestamp - self.pose_since >= POSE_TIME):
                self.impact = timestamp, self.pose
            self.pose = self.pose_since = None
            return None

        acc, gyro = values[:3], values[3:]
        gravity = math.hypot(*acc)
        if not 0.8 <= gravity <= 1.2 or math.hypot(*gyro) > math.radians(35):
            self.pose = self.pose_since = None
            return None
        direction = tuple(axis / gravity for axis in acc)
        if self.pose is None or _dot(self.pose, direction) < STABLE_DOT:
            self.pose, self.pose_since = direction, timestamp
        if self.impact is not None and timestamp - self.pose_since >= POSE_TIME:
            started, before = self.impact
            if max(_dot(before, self.pose), _dot(before, direction)) <= CHANGED_DOT:
                self.pose = self.pose_since = self.impact = None
                return started
        return None
