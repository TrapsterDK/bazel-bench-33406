use strict;
use warnings;

use Test::More tests => 1;

like(__FILE__, qr/Makefile\.PL\z/, 'Makefile.PL runs');
