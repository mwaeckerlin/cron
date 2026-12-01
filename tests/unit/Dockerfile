# Compiles tests/unit/scheduler.cpp together with cron.cpp and runs it.
FROM mwaeckerlin/very-base
RUN $PKG_INSTALL g++
WORKDIR /unit
COPY cron.cpp .
COPY tests/unit/scheduler.cpp .
RUN g++ -std=c++20 -o scheduler scheduler.cpp
CMD ["/unit/scheduler"]
