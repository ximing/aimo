import { mobilePage, redeemMobile } from '../../auth/oidc-mobile.js';
import { issueSession } from '../../auth/session.js';
import { ResponseUtil } from '../../utils/response.js';
import { UserService } from '../../services/user.service.js';
import { Body, Controller, Get, Post, QueryParam, Req, Res } from 'routing-controllers';
import { Service } from 'typedi';

import { OidcService } from '../../services/oidc.service.js';
import { logger } from '../../utils/logger.js';

import type { Request, Response } from 'express';

@Service()
@Controller('/api/v1/auth/oidc')
export class OidcV1Controller {
  constructor(private oidcService: OidcService, private users: UserService) {}

  @Get('/status')
  status(@Res() response: Response) {
    return response.json(this.oidcService.status());
  }

  @Get('/account')
  async account(@Req() request: Request, @Res() response: Response) {
    if (!request.user?.uid) {
      return response.status(401).json({ enabled: false, linked: false, hasPassword: false });
    }
    return response.json(await this.oidcService.account(request.user.uid));
  }

  @Get('/start')
  async start(
    @QueryParam('returnTo') returnTo: string,
    @Req() request: Request,
    @Res() response: Response
  ) {
    try {
      const location = await this.oidcService.begin(request, response, 'login', returnTo);
      response.redirect(location);
      return response;
    } catch {
      logger.error('oidc start failed');
      response.redirect('/auth?oidc_error=OIDC_UNAVAILABLE');
      return response;
    }
  }

  @Get('/bind/start')
  async bindStart(@Req() request: Request, @Res() response: Response) {
    try {
      const location = await this.oidcService.begin(request, response, 'bind', undefined);
      response.redirect(location);
      return response;
    } catch {
      logger.error('oidc bind start failed');
      response.redirect('/settings/account?oidc_error=OIDC_UNAVAILABLE');
      return response;
    }
  }

  @Post('/mobile-exchange')
  async mobileExchange(@Body() input: unknown, @Res() response: Response) {
    response.set('Cache-Control', 'no-store');
    const uid = this.oidcService.status().enabled ? redeemMobile(input) : undefined;
    const user = uid ? await this.users.findUserByUid(uid) : null;
    if (!user) return response.status(401).json({ code: 401, msg: '登录已失效，请重试' });
    const token = issueSession(response, user.uid);
    return response.json(ResponseUtil.success({
      token, user: { uid: user.uid, email: user.email, nickname: user.nickname },
    }));
  }

  @Get('/callback')
  async callback(@Req() request: Request, @Res() response: Response) {
    try {
      const location = await this.oidcService.complete(request, response);
      const page = mobilePage(location);
      if (page) return response.set(page.headers).type('html').send(page.html);
      response.redirect(location);
      return response;
    } catch {
      logger.error('oidc callback failed');
      response.redirect('/auth?oidc_error=OIDC_UNAVAILABLE');
      return response;
    }
  }
}
