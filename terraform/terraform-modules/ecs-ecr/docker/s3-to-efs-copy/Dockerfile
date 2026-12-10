# Copyright 2024, California Institute of Technology ("Caltech").
# U.S. Government sponsorship acknowledged.
#
# All rights reserved.
#
# Redistribution and use in source and binary forms, with or without
# modification, are permitted provided that the following conditions are met:
#
# * Redistributions of source code must retain the above copyright notice,
# this list of conditions and the following disclaimer.
# * Redistributions must reproduce the above copyright notice, this list of
# conditions and the following disclaimer in the documentation and/or other
# materials provided with the distribution.
# * Neither the name of Caltech nor its operating division, the Jet Propulsion
# Laboratory, nor the names of its contributors may be used to endorse or
# promote products derived from this software without specific prior written
# permission.
#
# THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
# AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
# IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
# ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER OR CONTRIBUTORS BE
# LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
# CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
# SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
# INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
# CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
# ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
# POSSIBILITY OF SUCH DAMAGE.

FROM public.ecr.aws/amazonlinux/amazonlinux:2023.12.20261204.0@sha256:3e7b0ffe7af430d7af252a12ecb419209afb008e3a3552fab7474ae3e513bbda AS builder

RUN yum -y install make tar \
    && yum -y groupinstall 'Development Tools' \
    && yum -y clean all

ENV CFITSIO_IMAGE_PATH https://heasarc.gsfc.nasa.gov/FTP/software/fitsio/c/cfitsio-4.4.0.tar.gz
ADD $CFITSIO_IMAGE_PATH cfitsio-4.4.0.tar.gz
# Explicit --prefix: CFITSIO's configure otherwise installs into its own source
# directory (/cfitsio-4.4.0/lib), not /usr/local.
RUN tar xvf cfitsio-4.4.0.tar.gz \
    && cd /cfitsio-4.4.0 \
    && ./configure --prefix=/usr/local \
    && make \
    && make install \
    && make funpack

FROM public.ecr.aws/amazonlinux/amazonlinux:2023.12.20261204.0@sha256:3e7b0ffe7af430d7af252a12ecb419209afb008e3a3552fab7474ae3e513bbda AS aws-builder

RUN yum -y install unzip \
    && curl "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o "awscliv2.zip" \
    && unzip awscliv2.zip \
    && /aws/install \
    && rm -rf aws*

FROM debian:trixie-20261123-slim@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0

RUN apt-get update \
    && apt-get -y upgrade \
    && apt-get -y install --no-install-recommends bash libbrotli1 zlib1g \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

COPY --from=aws-builder /usr/local/aws-cli /usr/local/aws-cli
RUN ln -s /usr/local/aws-cli/v2/current/bin/aws /usr/local/bin/aws

COPY --from=builder /cfitsio-4.4.0/funpack /usr/local/bin/funpack
COPY --from=builder /usr/local/lib/libcfitsio.so* /usr/local/lib/
# Fail the build if funpack can't find its shared libraries.
RUN ldconfig && ! ldd /usr/local/bin/funpack | grep -q "not found"

COPY entrypoint.sh /usr/local/bin/entrypoint.sh

# Run as non-root (the AWS CLI needs a writable home for its cache).
# ARCHIVE only reads the mount (objects written outside S3 Files show up as
# root:root 644, which this user can read) and copies S3 to S3. COPY/DELETE
# write under /mnt/data and would fail as this user; no DAG uses them.
RUN useradd --create-home --uid 10001 --user-group nucleus
USER nucleus

ENTRYPOINT ["bash", "/usr/local/bin/entrypoint.sh"]
