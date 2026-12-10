import { GlobalRegistrator } from '@happy-dom/global-registrator';
GlobalRegistrator.register();

import { afterEach } from 'bun:test';
import { cleanup, configure } from '@octanejs/testing-library';

configure({ asyncUtilTimeout: 1000 });
afterEach(cleanup);
